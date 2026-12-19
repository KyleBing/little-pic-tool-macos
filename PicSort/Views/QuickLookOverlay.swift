import SwiftUI
import AppKit

/// Content-area preview (space) or fullscreen slideshow. Does not change sort order.
struct QuickLookOverlay: View {
    @Environment(ImageSortStore.self) private var store
    @Binding var isPresented: Bool
    @Binding var isSlideshow: Bool
    @Binding var isPlaying: Bool
    @Binding var isCropping: Bool
    @Binding var dismissAfterCrop: Bool
    var cropCommitToken: Int

    var onStep: (Int, Bool) -> Void

    @State private var image: NSImage?
    @State private var loadedURL: URL?
    @State private var loadedRevision: Int = -1
    @State private var fullPixelSize: CGSize = .zero
    @State private var enteredFullscreen = false
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var magnifyBase: CGFloat = 1
    @State private var dragStart: CGSize = .zero
    @State private var measureLabel: String?
    @State private var cropRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    @State private var cropAspect: CropAspectPreset = .free
    @State private var isSavingCrop = false
    @State private var cropError: String?

    private let minZoom: CGFloat = 0.25
    private let maxZoom: CGFloat = 8

    private var item: ImageItem? { store.focusedItem }

    private var itemReloadKey: String {
        guard let item else { return "" }
        return "\(item.url.path)|\(item.contentRevision)"
    }

    private var isFullSizeReady: Bool {
        guard let item else { return false }
        return loadedURL == item.url
            && loadedRevision == item.contentRevision
            && fullPixelSize.width > 0
            && fullPixelSize.height > 0
    }

    private var pendingCropInsets: EdgeCropInsets {
        guard isFullSizeReady else { return EdgeCropInsets() }
        return ImageConvertService.cropInsets(
            for: cropRect,
            pixelWidth: Int(fullPixelSize.width.rounded()),
            pixelHeight: Int(fullPixelSize.height.rounded())
        )
    }

    private var canCommitCrop: Bool {
        isFullSizeReady && !pendingCropInsets.isEmpty && !isSavingCrop
    }

    private var indexLabel: String {
        let items = store.displayedItems
        guard let item, let idx = items.firstIndex(where: { $0.id == item.id }) else {
            return ""
        }
        return "\(idx + 1) / \(items.count)"
    }

    var body: some View {
        Group {
            if isSlideshow {
                slideshowBody
            } else {
                previewBody
            }
        }
        .task(id: itemReloadKey) {
            await loadCurrent()
        }
        .task(id: slideshowTaskID) {
            await runSlideshow()
        }
        .onChange(of: isSlideshow) { _, on in
            if on {
                isCropping = false
                dismissAfterCrop = false
                resetZoom()
                enterFullscreen()
            } else {
                exitFullscreenIfNeeded()
            }
        }
        .onChange(of: isCropping) { _, on in
            if on {
                resetZoom()
                resetCropState()
            } else {
                cropError = nil
            }
        }
        .onChange(of: item?.id) { _, _ in
            resetZoom()
            resetCropState()
        }
        .onChange(of: cropCommitToken) { _, _ in
            if isCropping, canCommitCrop {
                commitCrop(mode: .replaceOriginal)
            }
        }
        .onAppear {
            if isSlideshow {
                enterFullscreen()
            }
            if isCropping {
                resetZoom()
                resetCropState()
            }
        }
        .onDisappear {
            isPlaying = false
            isCropping = false
            dismissAfterCrop = false
            exitFullscreenIfNeeded()
        }
    }

    // MARK: - Preview (content area, zoomable)

    private var previewBody: some View {
        GeometryReader { geo in
            ZStack {
                // Solid gray — not a translucent dim overlay.
                Color(nsColor: .underPageBackgroundColor)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if !isCropping { dismiss() }
                    }

                VStack(spacing: 0) {
                    if isCropping {
                        cropTopBar
                    } else {
                        previewTopBar
                    }
                    imageStage(
                        in: geo.size,
                        chromeHeight: isCropping ? 136 : 88,
                        interactive: !isCropping
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if isCropping {
                        cropBottomBar
                    } else {
                        previewBottomBar
                    }
                }
            }
        }
        .background(
            ScrollWheelZoomMonitor(
                zoom: $zoom,
                magnifyBase: $magnifyBase,
                minZoom: minZoom,
                maxZoom: maxZoom,
                isEnabled: !isCropping
            )
        )
    }

    private var previewTopBar: some View {
        HStack(spacing: 10) {
            if let item {
                Text(item.displayName)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                if store.appMode == .sort,
                   let toName = store.plannedNames[item.id],
                   toName != item.displayName {
                    Image(systemName: "arrow.right")
                        .foregroundStyle(.tertiary)
                        .font(.caption)
                    Text(toName)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let measureLabel {
                Text(measureLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text("\(Int((zoom * 100).rounded()))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            if !indexLabel.isEmpty {
                Text(indexLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Button {
                dismissAfterCrop = false
                isCropping = true
            } label: {
                Image(systemName: "crop")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .hoverFeedback(cornerRadius: 6, fillOpacity: 0.1)
            .disabled(item == nil)
            .help("裁切图片")

            Button(action: dismiss) {
                Image(systemName: "xmark.circle.fill")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .hoverFeedback(cornerRadius: 6, fillOpacity: 0.1)
            .help("关闭")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var cropTopBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "crop")
                .foregroundStyle(Color.accentColor)
            Text("裁切")
                .font(.callout.weight(.semibold))
            if let item {
                Text(item.displayName)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let cropError {
                Text(cropError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(1)
            } else if isFullSizeReady {
                let origW = Int(fullPixelSize.width.rounded())
                let origH = Int(fullPixelSize.height.rounded())
                let insets = pendingCropInsets
                let outW = max(1, origW - insets.left - insets.right)
                let outH = max(1, origH - insets.top - insets.bottom)
                if insets.isEmpty {
                    Text("\(origW) × \(origH)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("\(origW) × \(origH)  →  \(outW) × \(outH)")
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(.primary)
                }
            }
            Button("重置") {
                resetCropState()
            }
            .buttonStyle(.borderless)
            .font(.callout)
            .disabled(pendingCropInsets.isEmpty && cropAspect == .free || isSavingCrop)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var cropBottomBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(CropAspectPreset.allCases) { preset in
                    let selected = cropAspect == preset
                    Button {
                        cropAspect = preset
                        if preset != .free, isFullSizeReady {
                            cropRect = ImageCropOverlay.fittedRect(
                                for: preset,
                                around: cropRect,
                                pixelSize: fullPixelSize
                            )
                        }
                    } label: {
                        Text(preset.title)
                            .font(.caption.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.accentColor : .secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(selected ? Color.accentColor.opacity(0.16) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(isSavingCrop)
                }
            }

            Spacer(minLength: 8)

            if isSavingCrop {
                ProgressView()
                    .controlSize(.small)
            }

            Button("取消") {
                finishCrop()
            }
            .buttonStyle(.bordered)
            .disabled(isSavingCrop)
            .help("取消裁切 (Esc)")

            Button("另存副本") {
                commitCrop(mode: .createNew)
            }
            .buttonStyle(.bordered)
            .disabled(!canCommitCrop)
            .help("在原目录保存裁切后的副本")

            Button("保存") {
                commitCrop(mode: .replaceOriginal)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canCommitCrop)
            .help("保存并替换原图 (↩)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var previewBottomBar: some View {
        HStack(spacing: 14) {
            Button {
                isSlideshow = true
                isPlaying = true
            } label: {
                Label("开始幻灯片", systemImage: "play.rectangle")
            }
            .buttonStyle(.borderless)

            Button {
                resetZoom()
            } label: {
                Label("适应窗口", systemImage: "arrow.up.left.and.arrow.down.right")
            }
            .buttonStyle(.borderless)
            .disabled(abs(zoom - 1) < 0.01 && pan == .zero)

            Spacer(minLength: 8)

            Text("←→ 切换 · 滚轮缩放 · 悬停量取 · 拖移平移 · 双击放大/还原 · 空格 / Esc 关闭")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    // MARK: - Slideshow (fullscreen)

    private var slideshowBody: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                    .ignoresSafeArea()

                imageStage(in: geo.size, chromeHeight: 0, interactive: false)
                    .frame(width: geo.size.width, height: geo.size.height)

                slideshowChrome(size: geo.size)
            }
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private func slideshowChrome(size: CGSize) -> some View {
        VStack {
            HStack {
                Spacer(minLength: 0)
                if !indexLabel.isEmpty {
                    Text(indexLabel)
                        .font(.system(.title3, design: .monospaced).weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.35), in: Capsule())
                        .padding(20)
                }
            }
            Spacer(minLength: 0)
            if !isPlaying {
                Text("已暂停 · 空格继续")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.bottom, 24)
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    // MARK: - Shared image stage

    private func resolvedDisplay() -> (image: NSImage, pixelSize: CGSize)? {
        guard let item else { return nil }
        let url = item.url
        if loadedURL == url, loadedRevision == item.contentRevision, let image {
            let size = (fullPixelSize.width > 0 && fullPixelSize.height > 0) ? fullPixelSize : image.size
            return (image, size)
        }
        if let hit = PreviewImageCache.shared.cachedPreview(for: url) {
            return (hit.nsImage, hit.fullPixelSize)
        }
        if let thumb = ThumbnailCache.shared.cachedAny(for: url) {
            let ns = NSImage(cgImage: thumb, size: NSSize(width: thumb.width, height: thumb.height))
            return (ns, ns.size)
        }
        return nil
    }

    private var prefersCropCheckerboard: Bool {
        guard isCropping, let ext = item?.fileExtension.lowercased() else { return false }
        return ["png", "gif", "webp", "tif", "tiff", "ico"].contains(ext)
    }

    @ViewBuilder
    private func imageStage(in size: CGSize, chromeHeight: CGFloat, interactive: Bool) -> some View {
        let horizontalInset: CGFloat = isSlideshow ? 0 : (isCropping ? 76 : 32)
        let available = CGSize(
            width: max(size.width - horizontalInset, 1),
            height: max(size.height - chromeHeight, 1)
        )
        ZStack {
            if let resolved = resolvedDisplay() {
                let image = resolved.image
                let fitted = Self.fittedSize(for: image.size, in: available)
                let display = isCropping ? fitted : CGSize(width: fitted.width * zoom, height: fitted.height * zoom)
                let pixelW = max(resolved.pixelSize.width, 1)
                let pixelH = max(resolved.pixelSize.height, 1)
                ZStack {
                    if prefersCropCheckerboard {
                        CheckerboardBackground(cellSize: 10)
                            .frame(width: display.width, height: display.height)
                    }
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(zoom > 1.5 ? .high : .medium)
                        .frame(width: display.width, height: display.height)
                        .overlay {
                            if !isCropping {
                                Rectangle()
                                    .strokeBorder(
                                        isSlideshow ? Color.white.opacity(0.4) : Color.primary.opacity(0.2),
                                        lineWidth: 1
                                    )
                            }
                        }

                    if isCropping {
                        ImageCropOverlay(
                            displaySize: display,
                            pixelSize: resolved.pixelSize,
                            cropRect: $cropRect,
                            aspectPreset: cropAspect
                        )
                    }
                }
                .offset(isCropping ? .zero : pan)
                .gesture(dragGesture(enabled: interactive))
                .simultaneousGesture(magnifyGesture(enabled: interactive))
                .onTapGesture(count: 2) {
                    guard interactive else { return }
                    if abs(zoom - 1) < 0.01 {
                        withAnimation(.easeOut(duration: 0.15)) {
                            zoom = 2
                            magnifyBase = 2
                        }
                    } else {
                        withAnimation(.easeOut(duration: 0.15)) { resetZoom() }
                    }
                }
                .onContinuousHover { phase in
                    guard interactive else {
                        measureLabel = nil
                        return
                    }
                    switch phase {
                    case .active(let location):
                        let ix = Int((location.x / display.width * pixelW).rounded(.down))
                        let iy = Int((location.y / display.height * pixelH).rounded(.down))
                        if ix >= 0, iy >= 0, ix < Int(pixelW), iy < Int(pixelH) {
                            let fromRight = Int(pixelW) - 1 - ix
                            let fromBottom = Int(pixelH) - 1 - iy
                            measureLabel = "\(ix),\(iy)  左\(ix) 上\(iy) 右\(fromRight) 下\(fromBottom)"
                        } else {
                            measureLabel = nil
                        }
                    case .ended:
                        measureLabel = nil
                    }
                }
            } else {
                ProgressView()
                    .controlSize(.large)
                    .tint(isSlideshow ? .white : .secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .contentShape(Rectangle())
    }

    private func dragGesture(enabled: Bool) -> some Gesture {
        DragGesture()
            .onChanged { value in
                guard enabled, zoom > 1.01 else { return }
                pan = CGSize(
                    width: dragStart.width + value.translation.width,
                    height: dragStart.height + value.translation.height
                )
            }
            .onEnded { _ in
                guard enabled else { return }
                dragStart = pan
            }
    }

    private func magnifyGesture(enabled: Bool) -> some Gesture {
        MagnificationGesture()
            .onChanged { value in
                guard enabled else { return }
                zoom = min(maxZoom, max(minZoom, magnifyBase * value))
            }
            .onEnded { _ in
                guard enabled else { return }
                magnifyBase = zoom
                if zoom <= 1.01 {
                    pan = .zero
                    dragStart = .zero
                }
            }
    }

    private var slideshowTaskID: String {
        "\(isSlideshow)-\(isPlaying)-\(store.slideshowInterval)-\(item?.id.uuidString ?? "")"
    }

    private static func fittedSize(for imageSize: NSSize, in bounds: CGSize) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0,
              bounds.width > 0, bounds.height > 0 else {
            return bounds
        }
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        return CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    }

    private func resetZoom() {
        zoom = 1
        pan = .zero
        magnifyBase = 1
        dragStart = .zero
        measureLabel = nil
    }

    private func resetCropState() {
        cropRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        cropAspect = .free
        cropError = nil
    }

    private func finishCrop() {
        guard !isSavingCrop else { return }
        let shouldDismiss = dismissAfterCrop
        isCropping = false
        dismissAfterCrop = false
        resetCropState()
        if shouldDismiss {
            dismiss()
        }
    }

    private func commitCrop(mode: EdgeCropOutputMode) {
        guard let item, canCommitCrop else { return }
        let rect = cropRect
        isSavingCrop = true
        cropError = nil
        Task { @MainActor in
            do {
                _ = try await store.cropSingleImage(item, normalizedRect: rect, outputMode: mode)
                await loadCurrent()
                isSavingCrop = false
                finishCrop()
            } catch {
                isSavingCrop = false
                cropError = error.localizedDescription
            }
        }
    }

    private func dismiss() {
        isPlaying = false
        isSlideshow = false
        isCropping = false
        dismissAfterCrop = false
        isPresented = false
        resetZoom()
        exitFullscreenIfNeeded()
    }

    private func enterFullscreen() {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        if !window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
            enteredFullscreen = true
        }
    }

    private func exitFullscreenIfNeeded() {
        guard enteredFullscreen else { return }
        enteredFullscreen = false
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow,
              window.styleMask.contains(.fullScreen) else { return }
        window.toggleFullScreen(nil)
    }

    private func loadCurrent() async {
        guard let item else {
            image = nil
            loadedURL = nil
            loadedRevision = -1
            fullPixelSize = .zero
            return
        }
        let url = item.url
        let revision = item.contentRevision
        let neighbors = PreviewImageCache.neighborURLs(
            around: item.id,
            in: store.displayedItems,
            wrap: true
        )

        var current: DecodedPreview?
        if let fullHit = PreviewImageCache.shared.cachedFull(for: url) {
            current = fullHit
        } else if let previewHit = PreviewImageCache.shared.cachedPreview(for: url) {
            current = previewHit
        }

        if let current {
            image = current.nsImage
            fullPixelSize = current.fullPixelSize
            loadedURL = url
            loadedRevision = revision
            PreviewImageCache.shared.prefetch(urls: neighbors)
        } else {
            if let loaded = await PreviewImageCache.shared.loadPreview(for: url, priority: .userInitiated) {
                guard !Task.isCancelled else { return }
                current = loaded
                image = loaded.nsImage
                fullPixelSize = loaded.fullPixelSize
                loadedURL = url
                loadedRevision = revision
            } else {
                guard !Task.isCancelled else { return }
                image = nil
                fullPixelSize = .zero
                loadedURL = nil
                loadedRevision = -1
            }
            PreviewImageCache.shared.prefetch(urls: neighbors)
        }

        // For huge images in interactive preview, silently upgrade to full resolution for zooming.
        guard !Task.isCancelled, !isSlideshow, let current, !current.isFullResolution else {
            return
        }
        if let full = await PreviewImageCache.shared.loadFull(for: url, priority: .utility) {
            guard !Task.isCancelled,
                  item.url == self.item?.url,
                  revision == self.item?.contentRevision else { return }
            image = full.nsImage
            fullPixelSize = full.fullPixelSize
            loadedURL = url
            loadedRevision = revision
        }
    }

    private func runSlideshow() async {
        guard isSlideshow, isPlaying else { return }
        let interval = max(0.1, store.slideshowInterval)
        do {
            try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
        } catch {
            return
        }
        guard !Task.isCancelled, isSlideshow, isPlaying else { return }
        onStep(1, true)
    }
}

/// Scroll-wheel zoom for space preview (macOS).
struct ScrollWheelZoomMonitor: NSViewRepresentable {
    @Binding var zoom: CGFloat
    @Binding var magnifyBase: CGFloat
    var minZoom: CGFloat
    var maxZoom: CGFloat
    var isEnabled: Bool = true

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.install()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.zoom = $zoom
        context.coordinator.magnifyBase = $magnifyBase
        context.coordinator.minZoom = minZoom
        context.coordinator.maxZoom = maxZoom
        context.coordinator.isEnabled = isEnabled
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(zoom: $zoom, magnifyBase: $magnifyBase, minZoom: minZoom, maxZoom: maxZoom, isEnabled: isEnabled)
    }

    final class Coordinator {
        var zoom: Binding<CGFloat>
        var magnifyBase: Binding<CGFloat>
        var minZoom: CGFloat
        var maxZoom: CGFloat
        var isEnabled: Bool
        private var monitor: Any?

        init(
            zoom: Binding<CGFloat>,
            magnifyBase: Binding<CGFloat>,
            minZoom: CGFloat,
            maxZoom: CGFloat,
            isEnabled: Bool
        ) {
            self.zoom = zoom
            self.magnifyBase = magnifyBase
            self.minZoom = minZoom
            self.maxZoom = maxZoom
            self.isEnabled = isEnabled
        }

        func install() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, self.isEnabled else { return event }
                let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.deltaY * 10
                guard abs(delta) > 0.1 else { return event }
                let factor = 1 + delta * 0.004
                let next = min(self.maxZoom, max(self.minZoom, self.zoom.wrappedValue * factor))
                self.zoom.wrappedValue = next
                self.magnifyBase.wrappedValue = next
                return nil
            }
        }

        func remove() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }
    }
}

/// Local key monitor so Space / arrows / Return work with AppKit first responders (table, etc.).
struct QuickLookKeyMonitor: NSViewRepresentable {
    @Binding var isPresented: Bool
    @Binding var isSlideshow: Bool
    @Binding var isPlaying: Bool
    var canPresent: () -> Bool
    var ensureFocus: () -> Void
    var step: (Int, Bool) -> Void
    var onBeginRename: () -> Void
    var onCancelRename: () -> Void
    var isRenaming: () -> Bool
    var isCropping: () -> Bool = { false }
    var onCancelCrop: () -> Void = {}
    var onCommitCrop: () -> Void = {}

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.install()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.isPresented = $isPresented
        context.coordinator.isSlideshow = $isSlideshow
        context.coordinator.isPlaying = $isPlaying
        context.coordinator.canPresent = canPresent
        context.coordinator.ensureFocus = ensureFocus
        context.coordinator.step = step
        context.coordinator.onBeginRename = onBeginRename
        context.coordinator.onCancelRename = onCancelRename
        context.coordinator.isRenaming = isRenaming
        context.coordinator.isCropping = isCropping
        context.coordinator.onCancelCrop = onCancelCrop
        context.coordinator.onCommitCrop = onCommitCrop
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            isPresented: $isPresented,
            isSlideshow: $isSlideshow,
            isPlaying: $isPlaying,
            canPresent: canPresent,
            ensureFocus: ensureFocus,
            step: step,
            onBeginRename: onBeginRename,
            onCancelRename: onCancelRename,
            isRenaming: isRenaming,
            isCropping: isCropping,
            onCancelCrop: onCancelCrop,
            onCommitCrop: onCommitCrop
        )
    }

    final class Coordinator {
        var isPresented: Binding<Bool>
        var isSlideshow: Binding<Bool>
        var isPlaying: Binding<Bool>
        var canPresent: () -> Bool
        var ensureFocus: () -> Void
        var step: (Int, Bool) -> Void
        var onBeginRename: () -> Void
        var onCancelRename: () -> Void
        var isRenaming: () -> Bool
        var isCropping: () -> Bool
        var onCancelCrop: () -> Void
        var onCommitCrop: () -> Void
        private var monitor: Any?

        init(
            isPresented: Binding<Bool>,
            isSlideshow: Binding<Bool>,
            isPlaying: Binding<Bool>,
            canPresent: @escaping () -> Bool,
            ensureFocus: @escaping () -> Void,
            step: @escaping (Int, Bool) -> Void,
            onBeginRename: @escaping () -> Void,
            onCancelRename: @escaping () -> Void,
            isRenaming: @escaping () -> Bool,
            isCropping: @escaping () -> Bool,
            onCancelCrop: @escaping () -> Void,
            onCommitCrop: @escaping () -> Void
        ) {
            self.isPresented = isPresented
            self.isSlideshow = isSlideshow
            self.isPlaying = isPlaying
            self.canPresent = canPresent
            self.ensureFocus = ensureFocus
            self.step = step
            self.onBeginRename = onBeginRename
            self.onCancelRename = onCancelRename
            self.isRenaming = isRenaming
            self.isCropping = isCropping
            self.onCancelCrop = onCancelCrop
            self.onCommitCrop = onCommitCrop
        }

        func install() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }

        func remove() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            // While preview/slideshow is open, always handle nav keys even if a
            // field editor somehow still holds first responder.
            let previewOpen = isPresented.wrappedValue
            let renaming = isRenaming()
            if !previewOpen, !renaming, Self.isEditingText { return event }

            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let hasMods = !flags.subtracting([.capsLock, .numericPad, .function]).isEmpty

            if previewOpen && isCropping() {
                switch event.keyCode {
                case 53: // Escape — cancel crop
                    guard !hasMods else { return event }
                    onCancelCrop()
                    return nil
                case 36, 76: // Return / keypad Enter — save crop
                    guard !hasMods else { return event }
                    onCommitCrop()
                    return nil
                case 49, 123, 124, 125, 126: // Consume Space / arrows while cropping
                    return nil
                default:
                    return event
                }
            }

            switch event.keyCode {
            case 36, 76: // Return / keypad Enter — inline rename (basename)
                guard !previewOpen, !hasMods else { return event }
                if renaming {
                    // Let the text field commit via its own Enter handling.
                    return event
                }
                onBeginRename()
                return nil

            case 49: // Space — slideshow: play/pause; preview: close; else: open preview
                guard !hasMods else { return event }
                if renaming { return event }
                if previewOpen, isSlideshow.wrappedValue {
                    isPlaying.wrappedValue.toggle()
                    return nil
                }
                if previewOpen {
                    isPresented.wrappedValue = false
                    isSlideshow.wrappedValue = false
                    isPlaying.wrappedValue = false
                    return nil
                }
                if canPresent() {
                    ensureFocus()
                    isPresented.wrappedValue = true
                    isSlideshow.wrappedValue = false
                    isPlaying.wrappedValue = false
                    return nil
                }
                return event

            case 53: // Escape — cancel rename, or exit preview / slideshow
                guard !hasMods else { return event }
                if renaming {
                    onCancelRename()
                    return nil
                }
                guard previewOpen else { return event }
                isPresented.wrappedValue = false
                isSlideshow.wrappedValue = false
                isPlaying.wrappedValue = false
                return nil

            case 123, 126: // Left / Up → previous
                guard previewOpen, !hasMods else { return event }
                // Wrap in preview too so continuous browsing never feels stuck.
                step(-1, true)
                return nil

            case 124, 125: // Right / Down → next
                guard previewOpen, !hasMods else { return event }
                step(1, true)
                return nil

            default:
                return event
            }
        }

        private static var isEditingText: Bool {
            guard let responder = NSApp.keyWindow?.firstResponder else { return false }
            if responder is NSTextView || responder is NSTextField { return true }
            let className = NSStringFromClass(type(of: responder))
            return className.contains("TextView") || className.contains("TextField")
        }
    }
}
