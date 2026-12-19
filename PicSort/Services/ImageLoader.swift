import Foundation
import AppKit
import ImageIO
import CoreImage

enum ImageLoader {
    static let supportedExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "bmp", "tiff", "tif",
        "heic", "heif", "webp", "ico", "jp2"
    ]

    private static let resourceKeys: [URLResourceKey] = [
        .isRegularFileKey,
        .fileSizeKey,
        .creationDateKey,
        .contentModificationDateKey
    ]

    static func loadImages(from directory: URL) throws -> [ImageItem] {
        let fm = FileManager.default
        let contents = try fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: resourceKeys,
            options: [.skipsHiddenFiles]
        )

        let images: [ImageItem] = contents.compactMap { url in
            let values = try? url.resourceValues(forKeys: Set(resourceKeys))
            guard values?.isRegularFile == true else { return nil }
            if url.lastPathComponent == GroupPersistence.fileName {
                return nil
            }
            guard supportedExtensions.contains(url.pathExtension.lowercased()) else {
                return nil
            }
            return ImageItem(
                url: url,
                fileSize: Int64(values?.fileSize ?? 0),
                creationDate: values?.creationDate,
                modificationDate: values?.contentModificationDate
            )
        }

        return images.sorted { lhs, rhs in
            compare(lhs, rhs, key: .name, ascending: true) == .orderedAscending
        }
    }

    static func compare(
        _ lhs: ImageItem,
        _ rhs: ImageItem,
        key: FileSortKey,
        ascending: Bool
    ) -> ComparisonResult {
        let primary: ComparisonResult
        switch key {
        case .name:
            primary = lhs.displayName.localizedStandardCompare(rhs.displayName)
        case .created:
            primary = compareOptionalDates(lhs.creationDate, rhs.creationDate)
        case .modified:
            primary = compareOptionalDates(lhs.modificationDate, rhs.modificationDate)
        case .size:
            if lhs.fileSize < rhs.fileSize {
                primary = .orderedAscending
            } else if lhs.fileSize > rhs.fileSize {
                primary = .orderedDescending
            } else {
                primary = .orderedSame
            }
        case .type:
            primary = lhs.fileExtension.lowercased()
                .localizedStandardCompare(rhs.fileExtension.lowercased())
        }

        let directed: ComparisonResult
        switch primary {
        case .orderedSame:
            directed = .orderedSame
        case .orderedAscending:
            directed = ascending ? .orderedAscending : .orderedDescending
        case .orderedDescending:
            directed = ascending ? .orderedDescending : .orderedAscending
        }

        if directed != .orderedSame {
            return directed
        }
        // Stable secondary: name ascending
        return lhs.displayName.localizedStandardCompare(rhs.displayName)
    }

    private static func compareOptionalDates(_ lhs: Date?, _ rhs: Date?) -> ComparisonResult {
        switch (lhs, rhs) {
        case (nil, nil):
            return .orderedSame
        case (nil, _):
            return .orderedDescending // missing dates last
        case (_, nil):
            return .orderedAscending
        case let (l?, r?):
            return l.compare(r)
        }
    }

    /// Pixel dimensions without fully decoding the bitmap when possible.
    static func pixelSize(of url: URL) -> CGSize {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return .zero
        }
        let w = props[kCGImagePropertyPixelWidth] as? CGFloat
            ?? (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        let h = props[kCGImagePropertyPixelHeight] as? CGFloat
            ?? (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        return CGSize(width: w, height: h)
    }

    /// Shared GPU-backed CIContext — avoids rebuilding Metal pipelines on every rotated image.
    private static let sharedCIContext = CIContext(options: [.useSoftwareRenderer: false])

    /// Decode for edge measure / hover px: bake EXIF orientation and set `NSImage.size`
    /// to true pixel size so guides match CGImage crop (not Retina “points”).
    static func imageForPixelMeasure(at url: URL) -> NSImage? {
        guard let upright = uprightFullCGImage(at: url) else {
            return nil
        }
        return NSImage(
            cgImage: upright,
            size: NSSize(width: upright.width, height: upright.height)
        )
    }

    /// Eagerly decode the full-resolution bitmap on the caller's thread with EXIF orientation baked in.
    static func uprightFullCGImage(at url: URL) -> CGImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary),
              CGImageSourceGetCount(source) > 0 else {
            return nil
        }
        let decodeOptions: [CFString: Any] = [
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceShouldCache: true
        ]
        guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, decodeOptions as CFDictionary) else {
            return nil
        }
        return uprightCGImage(cgImage, source: source)
    }

    /// Visually upright bitmap with EXIF orientation baked into pixels.
    static func uprightCGImage(_ image: CGImage, source: CGImageSource) -> CGImage {
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let raw = (props?[kCGImagePropertyOrientation] as? NSNumber)?.int32Value ?? 1
        guard raw != 1 else { return image }
        let oriented = CIImage(cgImage: image).oriented(forExifOrientation: raw)
        let rect = oriented.extent.integral
        guard let out = sharedCIContext.createCGImage(oriented, from: rect) else { return image }
        return out
    }

    /// Hardware-downsampled, EXIF-oriented, eagerly decoded preview bitmap.
    /// Always ignores tiny embedded EXIF thumbnails and never upscales smaller images.
    static func preview(for url: URL, maxPixelSize: CGFloat) -> (image: CGImage, fullPixelSize: CGSize)? {
        let maxSize = max(maxPixelSize, 1)
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary),
              CGImageSourceGetCount(source) > 0 else {
            return nil
        }

        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let rawW = props?[kCGImagePropertyPixelWidth] as? CGFloat
            ?? (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        let rawH = props?[kCGImagePropertyPixelHeight] as? CGFloat
            ?? (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        let orientation = (props?[kCGImagePropertyOrientation] as? NSNumber)?.int32Value ?? 1
        let swapsAxes = (5...8).contains(orientation)
        let declaredFull = swapsAxes ? CGSize(width: rawH, height: rawW) : CGSize(width: rawW, height: rawH)

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceShouldCache: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let fullSize = (declaredFull.width > 0 && declaredFull.height > 0)
            ? declaredFull
            : CGSize(width: cgImage.width, height: cgImage.height)
        return (cgImage, fullSize)
    }

    /// Decode a thumbnail as `CGImage` (safe to pass across threads; wrap in `NSImage` on the main actor).
    static func thumbnail(for url: URL, maxPixelSize: CGFloat = 256) -> CGImage? {
        let maxSize = max(maxPixelSize, 1)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else {
            return nil
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return cgImage
        }

        // Some formats / truncated files fail IfAbsent — force a scaled decode.
        let forced: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, forced as CFDictionary)
    }
}
