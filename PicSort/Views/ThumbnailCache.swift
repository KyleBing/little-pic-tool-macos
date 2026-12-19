import AppKit
import SwiftUI
import ImageIO

/// Thread-safe thumbnail cache keyed by file path.
/// Stores `CGImage` (not `NSImage`) so background decode + main-thread display stay reliable.
final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()

    private let lock = NSLock()
    private let cache = NSCache<NSString, CachedCGImage>()
    private var prewarmTask: Task<Void, Never>?
    private var generation: UInt64 = 0

    private init() {
        cache.countLimit = 1_200
        cache.totalCostLimit = 200 * 1024 * 1024
    }

    func cachedAny(for url: URL) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        return cache.object(forKey: key(for: url))?.image
    }

    func cached(for url: URL, maxPixelSize: CGFloat) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = cache.object(forKey: key(for: url)) else { return nil }
        // Larger (or equal) decode is fine — views scale down.
        guard entry.decodedMaxPixelSize + 1 >= Int(maxPixelSize) else { return nil }
        return entry.image
    }

    func image(for url: URL, maxPixelSize: CGFloat) -> CGImage? {
        let wanted = max(Int(maxPixelSize.rounded()), 1)
        let (cachedHit, gen): (CGImage?, UInt64) = lock.withLock {
            if let entry = cache.object(forKey: key(for: url)),
               entry.decodedMaxPixelSize + 1 >= wanted {
                return (entry.image, generation)
            }
            return (nil, generation)
        }
        if let cachedHit { return cachedHit }

        guard let cgImage = ImageLoader.thumbnail(for: url, maxPixelSize: CGFloat(wanted)) else {
            return nil
        }

        let entry = CachedCGImage(image: cgImage, decodedMaxPixelSize: wanted)
        let cost = max(cgImage.width * cgImage.height * 4, 1)
        return lock.withLock {
            guard generation == gen else { return cgImage }
            // Keep the larger decode if a concurrent load already stored one.
            if let existing = cache.object(forKey: key(for: url)),
               existing.decodedMaxPixelSize >= wanted {
                return existing.image
            }
            cache.setObject(entry, forKey: key(for: url), cost: cost)
            return cgImage
        }
    }

    func invalidate(url: URL) {
        let k = key(for: url)
        lock.withLock {
            cache.removeObject(forKey: k)
        }
        PreviewImageCache.shared.invalidate(url: url)
    }

    func clear() {
        lock.withLock {
            generation &+= 1
            prewarmTask?.cancel()
            prewarmTask = nil
            cache.removeAllObjects()
        }
        PreviewImageCache.shared.clear()
    }

    func prewarm(urls: [URL], maxPixelSize: CGFloat) {
        lock.withLock {
            prewarmTask?.cancel()
            prewarmTask = Task.detached(priority: .utility) {
                let maxConcurrent = 4
                var nextIndex = 0
                await withTaskGroup(of: Void.self) { group in
                    while nextIndex < min(maxConcurrent, urls.count) {
                        if Task.isCancelled { return }
                        let url = urls[nextIndex]
                        nextIndex += 1
                        group.addTask(priority: .utility) {
                            if Task.isCancelled { return }
                            _ = Self.shared.image(for: url, maxPixelSize: maxPixelSize)
                        }
                    }
                    while await group.next() != nil {
                        if Task.isCancelled || nextIndex >= urls.count { continue }
                        let url = urls[nextIndex]
                        nextIndex += 1
                        group.addTask(priority: .utility) {
                            if Task.isCancelled { return }
                            _ = Self.shared.image(for: url, maxPixelSize: maxPixelSize)
                        }
                    }
                }
            }
        }
    }

    private func key(for url: URL) -> NSString {
        url.path as NSString
    }
}

struct DecodedPreview: @unchecked Sendable {
    let cgImage: CGImage
    let fullPixelSize: CGSize
    let isFullResolution: Bool

    var nsImage: NSImage {
        NSImage(
            cgImage: cgImage,
            size: NSSize(width: cgImage.width, height: cgImage.height)
        )
    }
}

/// Thread-safe, eagerly-decoded cache for list preview and QuickLook/slideshow.
/// Shares screen-sized previews across views, keeps a small full-resolution tier for
/// zoomed inspection of huge photos, deduplicates in-flight loads, and prefetches neighbors.
final class PreviewImageCache: @unchecked Sendable {
    static let shared = PreviewImageCache()
    /// Crisp on 4K/5K Retina displays while keeping huge photos fast to decode.
    static let defaultMaxPixelSize: CGFloat = 2048

    private let lock = NSLock()
    private let previewCache = NSCache<NSString, CachedPreview>()
    private let fullCache = NSCache<NSString, CachedPreview>()
    private var inFlightPreview: [String: Task<DecodedPreview?, Never>] = [:]
    private var inFlightFull: [String: Task<DecodedPreview?, Never>] = [:]
    private var prefetchTask: Task<Void, Never>?
    private var generation: UInt64 = 0

    private init() {
        previewCache.countLimit = 48
        previewCache.totalCostLimit = 256 * 1024 * 1024
        fullCache.countLimit = 8
        fullCache.totalCostLimit = 256 * 1024 * 1024
    }

    func cachedPreview(for url: URL, minPixelSize: CGFloat = defaultMaxPixelSize) -> DecodedPreview? {
        let wanted = max(Int(minPixelSize.rounded()), 1)
        let k = url.path as NSString
        lock.lock()
        defer { lock.unlock() }
        if let full = fullCache.object(forKey: k) {
            return full.value
        }
        if let entry = previewCache.object(forKey: k),
           entry.value.isFullResolution || entry.decodedMaxPixelSize + 1 >= wanted {
            return entry.value
        }
        return nil
    }

    func cachedFull(for url: URL) -> DecodedPreview? {
        let k = url.path as NSString
        lock.lock()
        defer { lock.unlock() }
        if let full = fullCache.object(forKey: k) {
            return full.value
        }
        if let entry = previewCache.object(forKey: k), entry.value.isFullResolution {
            return entry.value
        }
        return nil
    }

    func loadPreview(
        for url: URL,
        maxPixelSize: CGFloat = defaultMaxPixelSize,
        priority: TaskPriority = .userInitiated
    ) async -> DecodedPreview? {
        if let hit = cachedPreview(for: url, minPixelSize: maxPixelSize) {
            return hit
        }
        let wanted = max(Int(maxPixelSize.rounded()), 1)
        let taskKey = url.path

        let task: Task<DecodedPreview?, Never> = lock.withLock {
            if let existing = inFlightPreview[taskKey] {
                return existing
            }
            let gen = generation
            let created = Task.detached(priority: priority) { () -> DecodedPreview? in
                defer {
                    self.lock.withLock {
                        if self.generation == gen {
                            self.inFlightPreview.removeValue(forKey: taskKey)
                        }
                    }
                }
                guard let result = ImageLoader.preview(for: url, maxPixelSize: CGFloat(wanted)) else {
                    return nil
                }
                let maxFull = max(result.fullPixelSize.width, result.fullPixelSize.height)
                let isFull = maxFull > 0 && Int(maxFull.rounded()) <= wanted + 1
                let decoded = DecodedPreview(
                    cgImage: result.image,
                    fullPixelSize: result.fullPixelSize,
                    isFullResolution: isFull
                )
                let cost = max(result.image.width * result.image.height * 4, 1)
                let entry = CachedPreview(value: decoded, decodedMaxPixelSize: wanted)
                let k = url.path as NSString
                self.lock.withLock {
                    if self.generation == gen {
                        self.previewCache.setObject(entry, forKey: k, cost: cost)
                    }
                }
                return decoded
            }
            inFlightPreview[taskKey] = created
            return created
        }

        return await task.value
    }

    func loadFull(for url: URL, priority: TaskPriority = .utility) async -> DecodedPreview? {
        if let hit = cachedFull(for: url) {
            return hit
        }
        let taskKey = url.path

        let task: Task<DecodedPreview?, Never> = lock.withLock {
            if let existing = inFlightFull[taskKey] {
                return existing
            }
            let gen = generation
            let created = Task.detached(priority: priority) { () -> DecodedPreview? in
                defer {
                    self.lock.withLock {
                        if self.generation == gen {
                            self.inFlightFull.removeValue(forKey: taskKey)
                        }
                    }
                }
                guard let cgImage = ImageLoader.uprightFullCGImage(at: url) else {
                    return nil
                }
                let size = CGSize(width: cgImage.width, height: cgImage.height)
                let decoded = DecodedPreview(
                    cgImage: cgImage,
                    fullPixelSize: size,
                    isFullResolution: true
                )
                let cost = max(cgImage.width * cgImage.height * 4, 1)
                let entry = CachedPreview(value: decoded, decodedMaxPixelSize: max(cgImage.width, cgImage.height))
                let k = url.path as NSString
                self.lock.withLock {
                    if self.generation == gen {
                        self.fullCache.setObject(entry, forKey: k, cost: cost)
                    }
                }
                return decoded
            }
            inFlightFull[taskKey] = created
            return created
        }

        return await task.value
    }

    /// Prefetch neighboring previews in priority order; cancels any previous prefetch wave.
    func prefetch(urls: [URL], maxPixelSize: CGFloat = defaultMaxPixelSize) {
        let targets = urls.filter { cachedPreview(for: $0, minPixelSize: maxPixelSize) == nil }
        lock.lock()
        prefetchTask?.cancel()
        guard !targets.isEmpty else {
            prefetchTask = nil
            lock.unlock()
            return
        }
        prefetchTask = Task.detached(priority: .utility) {
            for url in targets {
                if Task.isCancelled { return }
                _ = await self.loadPreview(for: url, maxPixelSize: maxPixelSize, priority: .utility)
            }
        }
        lock.unlock()
    }

    /// Helper to pick nearby URLs around `currentID` in browse order (+1, -1, +2, -2, +3).
    static func neighborURLs(
        around currentID: UUID,
        in items: [ImageItem],
        wrap: Bool,
        offsets: [Int] = [1, -1, 2, -2, 3]
    ) -> [URL] {
        let count = items.count
        guard count > 1, let idx = items.firstIndex(where: { $0.id == currentID }) else {
            return []
        }
        var seen: Set<String> = [items[idx].url.path]
        var result: [URL] = []
        for delta in offsets {
            let candidate: Int
            if wrap {
                candidate = ((idx + delta) % count + count) % count
            } else {
                candidate = idx + delta
                guard candidate >= 0, candidate < count else { continue }
            }
            let url = items[candidate].url
            if seen.insert(url.path).inserted {
                result.append(url)
            }
        }
        return result
    }

    func invalidate(url: URL) {
        let path = url.path
        let k = path as NSString
        lock.lock()
        inFlightPreview.removeValue(forKey: path)?.cancel()
        inFlightFull.removeValue(forKey: path)?.cancel()
        previewCache.removeObject(forKey: k)
        fullCache.removeObject(forKey: k)
        lock.unlock()
    }

    func clear() {
        lock.lock()
        generation &+= 1
        prefetchTask?.cancel()
        prefetchTask = nil
        inFlightPreview.removeAll()
        inFlightFull.removeAll()
        previewCache.removeAllObjects()
        fullCache.removeAllObjects()
        lock.unlock()
    }
}

private final class CachedPreview {
    let value: DecodedPreview
    let decodedMaxPixelSize: Int

    init(value: DecodedPreview, decodedMaxPixelSize: Int) {
        self.value = value
        self.decodedMaxPixelSize = decodedMaxPixelSize
    }
}

/// NSCache value wrapper.
private final class CachedCGImage {
    let image: CGImage
    let decodedMaxPixelSize: Int

    init(image: CGImage, decodedMaxPixelSize: Int) {
        self.image = image
        self.decodedMaxPixelSize = decodedMaxPixelSize
    }
}

struct CachedThumbnail: View {
    let url: URL
    var revision: Int = 0
    var maxPixelSize: CGFloat = 128
    var fitMode: ThumbnailFitMode = .crop
    /// Checkerboard only behind the image bitmap (visible through transparent pixels).
    var showsCheckerboard: Bool = true
    /// Stroke around the image bitmap itself (not the letterboxed cell).
    var imageBorderColor: Color = .clear
    var imageBorderWidth: CGFloat = 0

    @State private var image: NSImage?
    @State private var loadedKey: String?

    private var taskKey: String {
        "\(url.path)|\(Int(maxPixelSize))|\(revision)"
    }

    private var displayedImage: NSImage? {
        if loadedKey == taskKey, let image {
            return image
        }
        if let hit = ThumbnailCache.shared.cached(for: url, maxPixelSize: maxPixelSize) {
            return Self.nsImage(from: hit)
        }
        if let smaller = ThumbnailCache.shared.cachedAny(for: url) {
            return Self.nsImage(from: smaller)
        }
        return nil
    }

    /// Formats that commonly carry an alpha channel.
    private var prefersCheckerboard: Bool {
        guard showsCheckerboard else { return false }
        let ext = url.pathExtension.lowercased()
        return ["png", "gif", "webp", "tif", "tiff"].contains(ext)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // Letterbox / empty cell: no chrome — border is on the image only.
                Color.clear

                if let image = displayedImage {
                    let drawn = Self.drawnSize(
                        for: image.size,
                        in: geo.size,
                        fitMode: fitMode
                    )
                    ZStack {
                        // Checkerboard only under the image rect so opaque pixels
                        // cover it and empty letterbox stays clear.
                        if prefersCheckerboard {
                            CheckerboardBackground(cellSize: 8)
                        }
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.medium)
                            .aspectRatio(contentMode: fitMode == .crop ? .fill : .fit)
                            .frame(width: drawn.width, height: drawn.height)
                            .clipped()
                    }
                    .frame(width: drawn.width, height: drawn.height)
                    .clipped()
                    .overlay {
                        if imageBorderWidth > 0 {
                            Rectangle()
                                .strokeBorder(imageBorderColor, lineWidth: imageBorderWidth)
                        }
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .task(id: taskKey) {
            let currentKey = taskKey
            if let hit = ThumbnailCache.shared.cached(for: url, maxPixelSize: maxPixelSize) {
                image = Self.nsImage(from: hit)
                loadedKey = currentKey
                return
            }
            let size = maxPixelSize
            let loaded = await Task.detached(priority: .userInitiated) {
                ThumbnailCache.shared.image(for: url, maxPixelSize: size)
            }.value
            guard !Task.isCancelled else { return }
            if let loaded {
                image = Self.nsImage(from: loaded)
                loadedKey = currentKey
            }
        }
    }

    private static func nsImage(from cgImage: CGImage) -> NSImage {
        NSImage(
            cgImage: cgImage,
            size: NSSize(width: cgImage.width, height: cgImage.height)
        )
    }

    /// Crop → fill the cell; contain → letterbox to the image aspect.
    private static func drawnSize(
        for imageSize: CGSize,
        in bounds: CGSize,
        fitMode: ThumbnailFitMode
    ) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0,
              bounds.width > 0, bounds.height > 0 else {
            return bounds
        }
        switch fitMode {
        case .crop:
            return bounds
        case .contain:
            let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
            return CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        }
    }
}

/// Classic transparency checkerboard (light gray tiles).
struct CheckerboardBackground: View {
    var cellSize: CGFloat = 8
    var light: Color = Color(nsColor: .controlBackgroundColor)
    var dark: Color = Color.primary.opacity(0.08)

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(light))
            let cols = Int(ceil(size.width / cellSize))
            let rows = Int(ceil(size.height / cellSize))
            var darkPath = Path()
            for row in 0..<rows {
                let startCol = row % 2 == 0 ? 1 : 0
                var col = startCol
                while col < cols {
                    darkPath.addRect(CGRect(
                        x: CGFloat(col) * cellSize,
                        y: CGFloat(row) * cellSize,
                        width: cellSize,
                        height: cellSize
                    ))
                    col += 2
                }
            }
            context.fill(darkPath, with: .color(dark))
        }
        .allowsHitTesting(false)
    }
}
