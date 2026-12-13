import AppKit
import SwiftUI
import ImageIO

/// Thread-safe thumbnail cache keyed by file path.
/// Stores `CGImage` (not `NSImage`) so background decode + main-thread display stay reliable.
final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()

    private let lock = NSLock()
    private let cache = NSCache<NSString, CachedCGImage>()

    private init() {
        cache.countLimit = 1_200
        cache.totalCostLimit = 120 * 1024 * 1024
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
        lock.lock()
        if let entry = cache.object(forKey: key(for: url)),
           entry.decodedMaxPixelSize + 1 >= wanted {
            lock.unlock()
            return entry.image
        }
        lock.unlock()

        guard let cgImage = ImageLoader.thumbnail(for: url, maxPixelSize: CGFloat(wanted)) else {
            return nil
        }

        let entry = CachedCGImage(image: cgImage, decodedMaxPixelSize: wanted)
        let cost = max(cgImage.width * cgImage.height * 4, 1)
        lock.lock()
        // Keep the larger decode if a concurrent load already stored one.
        if let existing = cache.object(forKey: key(for: url)),
           existing.decodedMaxPixelSize >= wanted {
            lock.unlock()
            return existing.image
        }
        cache.setObject(entry, forKey: key(for: url), cost: cost)
        lock.unlock()
        return cgImage
    }

    func clear() {
        lock.lock()
        cache.removeAllObjects()
        lock.unlock()
    }

    func prewarm(urls: [URL], maxPixelSize: CGFloat) {
        Task.detached(priority: .utility) {
            for url in urls {
                _ = Self.shared.image(for: url, maxPixelSize: maxPixelSize)
            }
        }
    }

    private func key(for url: URL) -> NSString {
        url.path as NSString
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
    var maxPixelSize: CGFloat = 128
    var fitMode: ThumbnailFitMode = .crop
    /// Checkerboard only behind the image bitmap (visible through transparent pixels).
    var showsCheckerboard: Bool = true
    /// Stroke around the image bitmap itself (not the letterboxed cell).
    var imageBorderColor: Color = .clear
    var imageBorderWidth: CGFloat = 0

    @State private var image: NSImage?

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

                if let image {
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
        .task(id: "\(url.path)|\(Int(maxPixelSize))") {
            if let hit = ThumbnailCache.shared.cached(for: url, maxPixelSize: maxPixelSize) {
                image = Self.nsImage(from: hit)
                return
            }
            image = nil
            let size = maxPixelSize
            let loaded = await Task.detached(priority: .utility) {
                ThumbnailCache.shared.image(for: url, maxPixelSize: size)
            }.value
            if let loaded {
                image = Self.nsImage(from: loaded)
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
            let cols = Int(ceil(size.width / cellSize))
            let rows = Int(ceil(size.height / cellSize))
            for row in 0..<rows {
                for col in 0..<cols {
                    let isDark = (row + col) % 2 == 1
                    let rect = CGRect(
                        x: CGFloat(col) * cellSize,
                        y: CGFloat(row) * cellSize,
                        width: cellSize,
                        height: cellSize
                    )
                    context.fill(Path(rect), with: .color(isDark ? dark : light))
                }
            }
        }
        .allowsHitTesting(false)
    }
}
