import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers

struct ListSortView: View {
    @EnvironmentObject private var store: ImageSortStore
    /// Fraction of content width for the list (default half). Persists across selection changes.
    @AppStorage("listPreviewSplitFraction") private var listFraction: Double = 0.5
    @State private var isDraggingDivider = false
    @State private var dragStartFraction: Double?

    private let dividerWidth: CGFloat = 5
    private let minPaneFraction: CGFloat = 0.25

    var body: some View {
        GeometryReader { geo in
            let total = max(geo.size.width - dividerWidth, 1)
            let clamped = min(max(CGFloat(listFraction), minPaneFraction), 1 - minPaneFraction)
            let listWidth = total * clamped
            let previewWidth = total - listWidth

            HStack(spacing: 0) {
                ImageTableView(store: store)
                    .frame(width: listWidth, height: geo.size.height)

                splitDivider(totalWidth: total)

                previewPane
                    .frame(width: previewWidth, height: geo.size.height)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func splitDivider(totalWidth: CGFloat) -> some View {
        ZStack {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(width: 1)
            Color.clear
                .frame(width: dividerWidth)
                .contentShape(Rectangle())
                .onHover { hovering in
                    if hovering {
                        NSCursor.resizeLeftRight.push()
                    } else {
                        NSCursor.pop()
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if dragStartFraction == nil {
                                dragStartFraction = listFraction
                            }
                            isDraggingDivider = true
                            let start = dragStartFraction ?? 0.5
                            let proposed = (start * totalWidth + value.translation.width) / totalWidth
                            listFraction = Double(min(max(proposed, minPaneFraction), 1 - minPaneFraction))
                        }
                        .onEnded { _ in
                            isDraggingDivider = false
                            dragStartFraction = nil
                        }
                )
        }
        .frame(width: dividerWidth)
        .background(isDraggingDivider ? Color.accentColor.opacity(0.25) : Color.clear)
    }

    private var previewPane: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)

            if let item = store.focusedItem {
                VStack(spacing: 0) {
                    Text(item.displayName)
                        .font(.headline)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 8)

                    AsyncImagePreview(url: item.url)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.horizontal, 16)

                    if store.appMode == .sort,
                       let toName = store.plannedNames[item.id],
                       toName != item.displayName {
                        HStack(spacing: 8) {
                            Text(item.displayName)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Image(systemName: "arrow.right")
                                .foregroundStyle(.tertiary)
                            Text(toName)
                                .fontWeight(.medium)
                                .lineLimit(1)
                        }
                        .font(.caption)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                    }

                    ImageMetadataFooter(
                        item: item,
                        plannedName: store.appMode == .sort ? store.plannedNames[item.id] : nil
                    )
                }
            } else {
                ContentUnavailableView(
                    "选择一张图片",
                    systemImage: "photo",
                    description: Text("在左侧列表中点击以预览大图")
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}

// MARK: - Image preview

private struct AsyncImagePreview: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image {
                    let fitted = fittedSize(for: image.size, in: geo.size)
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: fitted.width, height: fitted.height)
                        .overlay {
                            Rectangle()
                                .strokeBorder(Color.primary.opacity(0.22), lineWidth: 1)
                        }
                        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                } else {
                    ProgressView()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .task(id: url) {
            image = await Task.detached(priority: .userInitiated) {
                NSImage(contentsOf: url)
            }.value
        }
    }

    private func fittedSize(for imageSize: NSSize, in bounds: CGSize) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0,
              bounds.width > 0, bounds.height > 0 else {
            return bounds
        }
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        return CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    }
}

// MARK: - Metadata footer

private struct ImageMetadataFooter: View {
    let item: ImageItem
    let plannedName: String?

    @State private var details = ImageFileDetails.empty

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy/MM/dd HH:mm:ss"
        return f
    }()

    private static let sizeFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useKB, .useMB, .useGB]
        f.countStyle = .file
        f.includesUnit = true
        f.isAdaptive = true
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
            LazyVGrid(
                columns: [
                    GridItem(.adaptive(minimum: 128, maximum: 220), spacing: 16, alignment: .topLeading)
                ],
                alignment: .leading,
                spacing: 10
            ) {
                ForEach(infoRows) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.label)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        Text(row.value)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .help(row.value)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .task(id: item.url) {
            details = await Task.detached(priority: .utility) {
                ImageFileDetails.load(for: item)
            }.value
        }
    }

    private var infoRows: [InfoRow] {
        var rows: [InfoRow] = [
            InfoRow(label: "文件名", value: item.displayName),
            InfoRow(label: "类型", value: details.typeLabel),
            InfoRow(label: "分辨率", value: details.resolutionLabel),
            InfoRow(label: "文件大小", value: Self.sizeFormatter.string(fromByteCount: item.fileSize)),
        ]

        if let created = item.creationDate {
            rows.append(InfoRow(label: "创建时间", value: Self.dateFormatter.string(from: created)))
        }
        if let modified = item.modificationDate {
            rows.append(InfoRow(label: "修改时间", value: Self.dateFormatter.string(from: modified)))
        }
        if let dpi = details.dpiLabel {
            rows.append(InfoRow(label: "分辨率 DPI", value: dpi))
        }
        if let color = details.colorSpaceLabel {
            rows.append(InfoRow(label: "色彩", value: color))
        }
        if let bitDepth = details.bitDepthLabel {
            rows.append(InfoRow(label: "位深", value: bitDepth))
        }
        if let plannedName, plannedName != item.displayName {
            rows.append(InfoRow(label: "计划名", value: plannedName))
        }
        rows.append(InfoRow(label: "路径", value: item.url.path))
        return rows
    }
}

private struct InfoRow: Identifiable {
    let id: String
    let label: String
    let value: String

    init(label: String, value: String) {
        self.id = label
        self.label = label
        self.value = value
    }
}

private struct ImageFileDetails: Sendable {
    var pixelWidth: Int
    var pixelHeight: Int
    var dpiWidth: Double?
    var dpiHeight: Double?
    var colorModel: String?
    var bitsPerPixel: Int?
    var utiDescription: String?

    static let empty = ImageFileDetails(
        pixelWidth: 0,
        pixelHeight: 0,
        dpiWidth: nil,
        dpiHeight: nil,
        colorModel: nil,
        bitsPerPixel: nil,
        utiDescription: nil
    )

    var resolutionLabel: String {
        guard pixelWidth > 0, pixelHeight > 0 else { return "—" }
        return "\(pixelWidth) × \(pixelHeight)"
    }

    var typeLabel: String {
        if let utiDescription, !utiDescription.isEmpty {
            return utiDescription
        }
        return "—"
    }

    var dpiLabel: String? {
        guard let dpiWidth, let dpiHeight, dpiWidth > 0, dpiHeight > 0 else { return nil }
        if abs(dpiWidth - dpiHeight) < 0.5 {
            return "\(Int(dpiWidth.rounded())) DPI"
        }
        return "\(Int(dpiWidth.rounded())) × \(Int(dpiHeight.rounded())) DPI"
    }

    var colorSpaceLabel: String? {
        colorModel
    }

    var bitDepthLabel: String? {
        guard let bitsPerPixel, bitsPerPixel > 0 else { return nil }
        return "\(bitsPerPixel) bit"
    }

    static func load(for item: ImageItem) -> ImageFileDetails {
        var details = ImageFileDetails.empty

        let size = ImageLoader.pixelSize(of: item.url)
        details.pixelWidth = Int(size.width.rounded())
        details.pixelHeight = Int(size.height.rounded())

        let ext = item.fileExtension.lowercased()
        switch ext {
        case "jpg", "jpeg": details.utiDescription = "JPEG 图像"
        case "png": details.utiDescription = "PNG 图像"
        case "heic", "heif": details.utiDescription = "HEIC 图像"
        case "gif": details.utiDescription = "GIF 图像"
        case "webp": details.utiDescription = "WebP 图像"
        case "tif", "tiff": details.utiDescription = "TIFF 图像"
        case "bmp": details.utiDescription = "BMP 图像"
        default:
            if let type = UTType(filenameExtension: item.fileExtension),
               let desc = type.localizedDescription {
                details.utiDescription = desc
            } else if !item.fileExtension.isEmpty {
                details.utiDescription = item.fileExtension.uppercased()
            }
        }

        guard let source = CGImageSourceCreateWithURL(item.url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return details
        }

        if let dpiW = props[kCGImagePropertyDPIWidth] as? Double {
            details.dpiWidth = dpiW
        } else if let dpiW = (props[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue {
            details.dpiWidth = dpiW
        }
        if let dpiH = props[kCGImagePropertyDPIHeight] as? Double {
            details.dpiHeight = dpiH
        } else if let dpiH = (props[kCGImagePropertyDPIHeight] as? NSNumber)?.doubleValue {
            details.dpiHeight = dpiH
        }

        if let model = props[kCGImagePropertyColorModel] as? String {
            details.colorModel = model
        }
        if let depth = props[kCGImagePropertyDepth] as? Int {
            details.bitsPerPixel = depth
        } else if let depth = (props[kCGImagePropertyDepth] as? NSNumber)?.intValue {
            details.bitsPerPixel = depth
        }

        return details
    }
}
