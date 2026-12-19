import Foundation
import AppKit
import ImageIO
import UniformTypeIdentifiers
import CoreGraphics

enum ConvertOutputFormat: String, CaseIterable, Identifiable {
    case png
    case jpeg
    case heic
    case tiff
    case gif
    case webp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .png: return "PNG"
        case .jpeg: return "JPEG"
        case .heic: return "HEIC"
        case .tiff: return "TIFF"
        case .gif: return "GIF"
        case .webp: return "WebP"
        }
    }

    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        default: return rawValue
        }
    }

    var utType: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .heic: return .heic
        case .tiff: return .tiff
        case .gif: return .gif
        case .webp: return .webP
        }
    }

    var supportsQuality: Bool {
        switch self {
        case .jpeg, .heic, .webp: return true
        case .png, .tiff, .gif: return false
        }
    }
}

enum ConvertResizeMode: String, CaseIterable, Identifiable {
    case none
    case percent
    case max

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "原尺寸"
        case .percent: return "百分比"
        case .max: return "最大宽高"
        }
    }
}

enum ConvertOutputDestination: String, CaseIterable, Identifiable {
    case currentFolder
    case subfolder
    case customFolder

    var id: String { rawValue }

    var title: String {
        switch self {
        case .currentFolder: return "当前文件夹"
        case .subfolder: return "子文件夹 converted/"
        case .customFolder: return "自选文件夹…"
        }
    }
}

enum EdgeCropOutputMode: String, CaseIterable, Identifiable, Sendable {
    case replaceOriginal
    case createNew

    var id: String { rawValue }

    var title: String {
        switch self {
        case .replaceOriginal: return "替换原文件"
        case .createNew: return "生成新文件"
        }
    }
}

struct EdgeCropInsets: Sendable, Equatable {
    var top: Int = 0
    var right: Int = 0
    var bottom: Int = 0
    var left: Int = 0

    var isEmpty: Bool {
        top == 0 && right == 0 && bottom == 0 && left == 0
    }

    var isUniform: Bool {
        top == right && right == bottom && bottom == left
    }

    var summary: String {
        if isEmpty { return "不裁切" }
        if isUniform { return "四周 \(top)px" }
        return "上\(top) 右\(right) 下\(bottom) 左\(left)"
    }

    mutating func setAll(_ value: Int) {
        let v = max(0, value)
        top = v
        right = v
        bottom = v
        left = v
    }
}

struct ConvertOptions: Sendable {
    var format: ConvertOutputFormat = .jpeg
    /// 0.1 ... 1.0
    var quality: Double = 0.9
    var resizeMode: ConvertResizeMode = .none
    var resizePercent: Int = 100
    var maxWidth: Int = 0
    var maxHeight: Int = 0
    var destination: ConvertOutputDestination = .currentFolder
}

struct ConvertedFileRecord: Sendable, Identifiable, Hashable {
    let id: UUID
    let sourceURL: URL
    let sourceName: String
    let destinationURL: URL
    let destinationName: String
    let beforeBytes: Int64
    let afterBytes: Int64
}

struct ConvertJobResult: Sendable {
    var converted: Int = 0
    var skipped: Int = 0
    var failed: Int = 0
    var errors: [String] = []
    var beforeBytes: Int64 = 0
    var afterBytes: Int64 = 0
    var records: [ConvertedFileRecord] = []
    var wroteBesideSources: Bool = false
    var outputDirectoryPath: String = ""

    var savedBytes: Int64 { beforeBytes - afterBytes }

    var sizeChangeRatio: Double {
        guard beforeBytes > 0 else { return 0 }
        return Double(afterBytes - beforeBytes) / Double(beforeBytes)
    }
}

enum ByteFormat {
    static func string(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    static func signedDelta(_ bytes: Int64) -> String {
        if bytes == 0 { return "无变化" }
        let abs = string(abs(bytes))
        return bytes < 0 ? "减小 \(abs)" : "增加 \(abs)"
    }
}

enum ImageConvertService {
    static let subfolderName = "converted"
    static let cropSubfolderName = "cropped"

    static func resolveOutputSize(
        srcW: Int,
        srcH: Int,
        mode: ConvertResizeMode,
        percent: Int,
        maxWidth: Int,
        maxHeight: Int
    ) -> (width: Int, height: Int) {
        guard srcW > 0, srcH > 0 else { return (1, 1) }
        switch mode {
        case .none:
            return (srcW, srcH)
        case .percent:
            let p = Double(min(100, max(1, percent))) / 100.0
            return (
                max(1, Int((Double(srcW) * p).rounded())),
                max(1, Int((Double(srcH) * p).rounded()))
            )
        case .max:
            let imageMax = max(srcW, srcH)
            let maxW = maxWidth > 0 ? min(maxWidth, imageMax) : 0
            let maxH = maxHeight > 0 ? min(maxHeight, imageMax) : 0
            if maxW == 0 && maxH == 0 { return (srcW, srcH) }
            var scale = 1.0
            if maxW > 0 { scale = min(scale, Double(maxW) / Double(srcW)) }
            if maxH > 0 { scale = min(scale, Double(maxH) / Double(srcH)) }
            scale = min(1.0, scale)
            return (
                max(1, Int((Double(srcW) * scale).rounded())),
                max(1, Int((Double(srcH) * scale).rounded()))
            )
        }
    }

    static func uniqueDestinationURL(in directory: URL, baseName: String, ext: String) -> URL {
        let fm = FileManager.default
        var candidate = directory.appendingPathComponent("\(baseName).\(ext)")
        if !fm.fileExists(atPath: candidate.path) {
            return candidate
        }
        var index = 1
        while true {
            candidate = directory.appendingPathComponent("\(baseName)_\(index).\(ext)")
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
            index += 1
        }
    }

    static func resolveOutputDirectory(
        folderURL: URL,
        destination: ConvertOutputDestination,
        customFolderURL: URL?
    ) throws -> URL {
        switch destination {
        case .currentFolder:
            return folderURL
        case .subfolder:
            let dir = folderURL.appendingPathComponent(subfolderName, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        case .customFolder:
            guard let customFolderURL else {
                throw ConvertError.noCustomFolder
            }
            try FileManager.default.createDirectory(at: customFolderURL, withIntermediateDirectories: true)
            return customFolderURL
        }
    }

    static func convert(
        items: [ImageItem],
        folderURL: URL,
        options: ConvertOptions,
        customFolderURL: URL?,
        progress: ((Int, Int) -> Void)? = nil
    ) throws -> ConvertJobResult {
        let outputDir = try resolveOutputDirectory(
            folderURL: folderURL,
            destination: options.destination,
            customFolderURL: customFolderURL
        )
        let wroteBeside = outputDir.standardizedFileURL == folderURL.standardizedFileURL
        var result = ConvertJobResult(
            wroteBesideSources: wroteBeside,
            outputDirectoryPath: outputDir.path
        )
        let total = items.count

        for (index, item) in items.enumerated() {
            progress?(index, total)
            do {
                let outcome = try convertOne(item: item, outputDir: outputDir, options: options)
                switch outcome {
                case .converted(let record):
                    result.converted += 1
                    result.beforeBytes += record.beforeBytes
                    result.afterBytes += record.afterBytes
                    result.records.append(record)
                case .skipped:
                    result.skipped += 1
                }
            } catch {
                result.failed += 1
                result.errors.append("\(item.displayName)：\(error.localizedDescription)")
            }
        }
        progress?(total, total)
        return result
    }

    static func totalFileBytes(for items: [ImageItem]) -> Int64 {
        items.reduce(0) { partial, item in
            partial + fileByteCount(at: item.url)
        }
    }

    static func fileByteCount(at url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        if let size = values?.fileSize {
            return Int64(size)
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        if let size = attrs?[.size] as? NSNumber {
            return size.int64Value
        }
        return 0
    }

    private enum OneOutcome {
        case converted(ConvertedFileRecord)
        case skipped
    }

    private static func convertOne(
        item: ImageItem,
        outputDir: URL,
        options: ConvertOptions
    ) throws -> OneOutcome {
        guard let source = CGImageSourceCreateWithURL(item.url as CFURL, nil) else {
            throw ConvertError.cannotRead(item.displayName)
        }
        guard CGImageSourceGetCount(source) > 0,
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ConvertError.cannotRead(item.displayName)
        }

        let srcW = cgImage.width
        let srcH = cgImage.height
        let target = resolveOutputSize(
            srcW: srcW,
            srcH: srcH,
            mode: options.resizeMode,
            percent: options.resizePercent,
            maxWidth: options.maxWidth,
            maxHeight: options.maxHeight
        )
        let needsResize = target.width != srcW || target.height != srcH
        let sameExt = item.fileExtension.lowercased() == options.format.fileExtension
        let destCandidate = outputDir
            .appendingPathComponent(item.originalName)
            .appendingPathExtension(options.format.fileExtension)

        // Skip no-op: same folder path, same format, no resize.
        if destCandidate.standardizedFileURL == item.url.standardizedFileURL,
           sameExt,
           !needsResize {
            return .skipped
        }

        let imageToWrite: CGImage
        if needsResize {
            guard let resized = resize(cgImage, width: target.width, height: target.height) else {
                throw ConvertError.resizeFailed(item.displayName)
            }
            imageToWrite = resized
        } else {
            imageToWrite = cgImage
        }

        let destURL = uniqueDestinationURL(
            in: outputDir,
            baseName: item.originalName,
            ext: options.format.fileExtension
        )

        // If uniqueDestination still picked the source itself (same path), skip.
        if destURL.standardizedFileURL == item.url.standardizedFileURL {
            return .skipped
        }

        let beforeBytes = fileByteCount(at: item.url)
        try write(
            image: imageToWrite,
            to: destURL,
            format: options.format,
            quality: options.quality,
            source: source
        )
        let afterBytes = fileByteCount(at: destURL)
        let record = ConvertedFileRecord(
            id: item.id,
            sourceURL: item.url,
            sourceName: item.displayName,
            destinationURL: destURL,
            destinationName: destURL.lastPathComponent,
            beforeBytes: beforeBytes,
            afterBytes: afterBytes
        )
        return .converted(record)
    }

    /// Batch crop edges — either replacing originals or writing new `_cropped` files beside them, without format conversion.
    static func cropEdges(
        items: [ImageItem],
        folderURL: URL,
        insets: EdgeCropInsets,
        outputMode: EdgeCropOutputMode,
        progress: ((Int, Int) -> Void)? = nil
    ) throws -> ConvertJobResult {
        guard !insets.isEmpty else {
            throw ConvertError.cropEmpty
        }
        var result = ConvertJobResult(
            wroteBesideSources: true,
            outputDirectoryPath: folderURL.path
        )
        let total = items.count

        for (index, item) in items.enumerated() {
            progress?(index, total)
            do {
                let record = try cropOne(item: item, insets: insets, outputMode: outputMode)
                result.converted += 1
                result.beforeBytes += record.beforeBytes
                result.afterBytes += record.afterBytes
                result.records.append(record)
            } catch {
                result.failed += 1
                result.errors.append("\(item.displayName)：\(error.localizedDescription)")
            }
        }
        progress?(total, total)
        return result
    }

    struct SingleCropResult: Sendable {
        let record: ConvertedFileRecord
        let convertedToPNGFallback: Bool
        let outputWidth: Int
        let outputHeight: Int
    }

    /// Convert a normalized top-left-origin crop rect `[0, 1] × [0, 1]` into integer pixel insets.
    static func cropInsets(for normalizedRect: CGRect, pixelWidth: Int, pixelHeight: Int) -> EdgeCropInsets {
        let w = max(1, pixelWidth)
        let h = max(1, pixelHeight)
        let clampedX = min(max(normalizedRect.minX, 0), 1)
        let clampedY = min(max(normalizedRect.minY, 0), 1)
        let clampedMaxX = min(max(normalizedRect.maxX, clampedX), 1)
        let clampedMaxY = min(max(normalizedRect.maxY, clampedY), 1)

        let left = max(0, min(w - 1, Int((clampedX * CGFloat(w)).rounded())))
        let top = max(0, min(h - 1, Int((clampedY * CGFloat(h)).rounded())))
        let rightEdge = max(left + 1, min(w, Int((clampedMaxX * CGFloat(w)).rounded())))
        let bottomEdge = max(top + 1, min(h, Int((clampedMaxY * CGFloat(h)).rounded())))
        return EdgeCropInsets(
            top: top,
            right: w - rightEdge,
            bottom: h - bottomEdge,
            left: left
        )
    }

    /// Crop a single image by a normalized top-left-origin rect.
    static func cropSingleImage(
        item: ImageItem,
        normalizedRect: CGRect,
        outputMode: EdgeCropOutputMode
    ) throws -> SingleCropResult {
        guard let source = CGImageSourceCreateWithURL(item.url as CFURL, nil) else {
            throw ConvertError.cannotRead(item.displayName)
        }
        guard CGImageSourceGetCount(source) > 0,
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ConvertError.cannotRead(item.displayName)
        }

        let upright = ImageLoader.uprightCGImage(cgImage, source: source)
        let insets = cropInsets(for: normalizedRect, pixelWidth: upright.width, pixelHeight: upright.height)
        guard !insets.isEmpty else {
            throw ConvertError.cropEmpty
        }
        let cropped = try applyEdgeCrop(upright, insets: insets, name: item.displayName)
        return try saveCroppedImage(
            cropped,
            item: item,
            source: source,
            outputMode: outputMode
        )
    }

    private static func cropOne(
        item: ImageItem,
        insets: EdgeCropInsets,
        outputMode: EdgeCropOutputMode
    ) throws -> ConvertedFileRecord {
        guard let source = CGImageSourceCreateWithURL(item.url as CFURL, nil) else {
            throw ConvertError.cannotRead(item.displayName)
        }
        guard CGImageSourceGetCount(source) > 0,
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ConvertError.cannotRead(item.displayName)
        }

        // Bake EXIF orientation first so "上/下" match what the user sees when measuring.
        let upright = ImageLoader.uprightCGImage(cgImage, source: source)
        let cropped = try applyEdgeCrop(upright, insets: insets, name: item.displayName)
        return try saveCroppedImage(
            cropped,
            item: item,
            source: source,
            outputMode: outputMode
        ).record
    }

    private static let writableTypeIdentifiers: Set<String> = {
        Set((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? [])
    }()

    private static func resolveWritableCropFormat(
        forExtension ext: String,
        width: Int,
        height: Int
    ) -> (utType: UTType, ext: String, supportsQuality: Bool, didFallbackToPNG: Bool) {
        let lower = ext.isEmpty ? "png" : ext.lowercased()
        let preferred: (UTType, Bool)
        switch lower {
        case "jpg", "jpeg", "jfif", "jpe": preferred = (.jpeg, true)
        case "png": preferred = (.png, false)
        case "heic", "heif": preferred = (.heic, true)
        case "tif", "tiff": preferred = (.tiff, false)
        case "gif": preferred = (.gif, false)
        case "bmp": preferred = (.bmp, false)
        case "jp2": preferred = (UTType("public.jpeg-2000") ?? .png, true)
        case "ico": preferred = (.ico, false)
        case "webp": preferred = (.webP, true)
        default:
            preferred = (UTType(filenameExtension: lower) ?? .png, false)
        }

        let icoTooLarge = preferred.0 == .ico && (width > 256 || height > 256)
        if !icoTooLarge && writableTypeIdentifiers.contains(preferred.0.identifier) {
            return (preferred.0, lower, preferred.1, false)
        }
        return (.png, "png", false, lower != "png")
    }

    private static func saveCroppedImage(
        _ cropped: CGImage,
        item: ImageItem,
        source: CGImageSource,
        outputMode: EdgeCropOutputMode
    ) throws -> SingleCropResult {
        let resolved = resolveWritableCropFormat(
            forExtension: item.fileExtension,
            width: cropped.width,
            height: cropped.height
        )
        let beforeBytes = fileByteCount(at: item.url)

        let directory = item.url.deletingLastPathComponent()
        let tempName = ".__picsort_crop_\(UUID().uuidString).\(resolved.ext)"
        let tempURL = directory.appendingPathComponent(tempName)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        // Orientation already baked into pixels — do not re-tag the old EXIF orientation.
        try write(
            image: cropped,
            to: tempURL,
            utType: resolved.utType,
            supportsQuality: resolved.supportsQuality,
            quality: 0.95,
            source: source,
            preserveOrientation: false
        )

        let fm = FileManager.default
        let destinationURL: URL
        switch outputMode {
        case .replaceOriginal:
            if resolved.didFallbackToPNG {
                let dest = uniqueDestinationURL(in: directory, baseName: item.baseName, ext: resolved.ext)
                try fm.moveItem(at: tempURL, to: dest)
                if fm.fileExists(atPath: item.url.path) {
                    var resulting: NSURL?
                    try? fm.trashItem(at: item.url, resultingItemURL: &resulting)
                }
                destinationURL = dest
            } else {
                if fm.fileExists(atPath: item.url.path) {
                    _ = try fm.replaceItemAt(item.url, withItemAt: tempURL, backupItemName: nil, options: [])
                } else {
                    try fm.moveItem(at: tempURL, to: item.url)
                }
                destinationURL = item.url
            }
        case .createNew:
            let dest = uniqueDestinationURL(in: directory, baseName: "\(item.baseName)_cropped", ext: resolved.ext)
            try fm.moveItem(at: tempURL, to: dest)
            destinationURL = dest
        }

        let afterBytes = fileByteCount(at: destinationURL)
        let record = ConvertedFileRecord(
            id: item.id,
            sourceURL: item.url,
            sourceName: item.displayName,
            destinationURL: destinationURL,
            destinationName: destinationURL.lastPathComponent,
            beforeBytes: beforeBytes,
            afterBytes: afterBytes
        )
        return SingleCropResult(
            record: record,
            convertedToPNGFallback: resolved.didFallbackToPNG,
            outputWidth: cropped.width,
            outputHeight: cropped.height
        )
    }

    /// Crop edges on an already-upright image.
    /// `上` removes rows from the visual top; does not flip the bitmap.
    private static func applyEdgeCrop(
        _ image: CGImage,
        insets: EdgeCropInsets,
        name: String
    ) throws -> CGImage {
        guard !insets.isEmpty else { return image }
        let w = image.width
        let h = image.height
        let left = max(0, insets.left)
        let right = max(0, insets.right)
        let top = max(0, insets.top)
        let bottom = max(0, insets.bottom)
        let newW = w - left - right
        let newH = h - top - bottom
        guard newW > 0, newH > 0 else {
            throw ConvertError.cropTooLarge(name)
        }

        // CGContext / CGImage: origin at bottom-left, +y up.
        // Visual top is high Y, so kept region starts at y = bottom.
        let sourceSpace = image.colorSpace
        let colorSpace: CGColorSpace
        if let sourceSpace, sourceSpace.model == .rgb, sourceSpace.supportsOutput {
            colorSpace = sourceSpace
        } else {
            colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }
        let hasAlpha: Bool = {
            switch image.alphaInfo {
            case .premultipliedFirst, .premultipliedLast, .first, .last:
                return true
            default:
                return false
            }
        }()
        let bitmapInfo = (hasAlpha ? CGImageAlphaInfo.premultipliedLast : CGImageAlphaInfo.noneSkipLast).rawValue
        guard let ctx = CGContext(
            data: nil,
            width: newW,
            height: newH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw ConvertError.cropFailed(name)
        }
        ctx.interpolationQuality = .none
        // Offset source so left/bottom fall outside the context; top/right are clipped by bounds.
        // Example: top=41, bottom=0 → draw at y=0 into height h-41 → drops the top 41 rows.
        ctx.draw(
            image,
            in: CGRect(
                x: -CGFloat(left),
                y: -CGFloat(bottom),
                width: CGFloat(w),
                height: CGFloat(h)
            )
        )
        guard let cropped = ctx.makeImage() else {
            throw ConvertError.cropFailed(name)
        }
        return cropped
    }

    private static func resize(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private static func write(
        image: CGImage,
        to url: URL,
        format: ConvertOutputFormat,
        quality: Double,
        source: CGImageSource,
        preserveOrientation: Bool = true
    ) throws {
        try write(
            image: image,
            to: url,
            utType: format.utType,
            supportsQuality: format.supportsQuality,
            quality: quality,
            source: source,
            preserveOrientation: preserveOrientation
        )
    }

    private static func write(
        image: CGImage,
        to url: URL,
        utType: UTType,
        supportsQuality: Bool,
        quality: Double,
        source: CGImageSource,
        preserveOrientation: Bool = true
    ) throws {
        let type = utType.identifier as CFString
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type, 1, nil) else {
            throw ConvertError.cannotWrite(url.lastPathComponent)
        }

        var props: [CFString: Any] = [:]
        if supportsQuality {
            let q = min(1.0, max(0.1, quality))
            props[kCGImageDestinationLossyCompressionQuality] = q
        }

        // Preserve orientation / DPI when available
        if let sourceProps = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            if preserveOrientation, let orientation = sourceProps[kCGImagePropertyOrientation] {
                props[kCGImagePropertyOrientation] = orientation
            }
            if let dpiWidth = sourceProps[kCGImagePropertyDPIWidth] {
                props[kCGImagePropertyDPIWidth] = dpiWidth
            }
            if let dpiHeight = sourceProps[kCGImagePropertyDPIHeight] {
                props[kCGImagePropertyDPIHeight] = dpiHeight
            }
        }

        CGImageDestinationAddImage(destination, image, props as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: url)
            throw ConvertError.cannotWrite(url.lastPathComponent)
        }
    }
}

enum ConvertError: LocalizedError {
    case noCustomFolder
    case cannotRead(String)
    case cannotWrite(String)
    case resizeFailed(String)
    case cropEmpty
    case cropTooLarge(String)
    case cropFailed(String)

    var errorDescription: String? {
        switch self {
        case .noCustomFolder:
            return "请先选择输出文件夹"
        case .cannotRead(let name):
            return "无法读取 \(name)"
        case .cannotWrite(let name):
            return "无法写入 \(name)"
        case .resizeFailed(let name):
            return "缩放失败 \(name)"
        case .cropEmpty:
            return "请先设置要裁切的边缘像素"
        case .cropTooLarge(let name):
            return "裁切过大，\(name) 剩余尺寸无效"
        case .cropFailed(let name):
            return "裁切失败 \(name)"
        }
    }
}

/// Thread-safe progress for background convert jobs.
final class ConvertProgressBox: @unchecked Sendable {
    private let lock = NSLock()
    private var done = 0
    private var total = 0

    func update(done: Int, total: Int) {
        lock.lock()
        self.done = done
        self.total = total
        lock.unlock()
    }

    func snapshot() -> (done: Int, total: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (done, total)
    }
}
