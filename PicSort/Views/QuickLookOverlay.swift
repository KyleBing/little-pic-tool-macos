import SwiftUI
import AppKit

/// Content-area preview (space) or fullscreen slideshow. Does not change sort order.
struct QuickLookOverlay: View {
    @EnvironmentObject private var store: ImageSortStore
    @Binding var isPresented: Bool
    @Binding var isSlideshow: Bool
    @Binding var isPlaying: Bool

    var onStep: (Int, Bool) -> Void

    @State private var image: NSImage?
    @State private var loadedURL: URL?
    @State private var enteredFullscreen = false
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var magnifyBase: CGFloat = 1
    @State private var dragStart: CGSize = .zero
    @State private var measureLabel: String?

    private let minZoom: CGFloat = 0.25
    private let maxZoom: CGFloat = 8

    private var item: ImageItem? { store.focusedItem }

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
        .task(id: item?.url) {
            await loadCurrent()
        }
        .task(id: slideshowTaskID) {
            await runSlideshow()
        }
        .onChange(of: isSlideshow) { _, on in
            if on {
                resetZoom()
                enterFullscreen()
            } else {
                exitFullscreenIfNeeded()
            }
        }
        .onChange(of: item?.id) { _, _ in
            resetZoom()
        }
        .onAppear {
            if isSlideshow {
                enterFullscreen()
            }
        }
        .onDisappear {
            isPlaying = false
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
                    .onTapGesture { dismiss() }

                VStack(spacing: 0) {
                    previewTopBar
                    imageStage(in: geo.size, chromeHeight: 88, interactive: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    previewBottomBar
                }
            }
        }
        .background(
            ScrollWheelZoomMonitor(
                zoom: $zoom,
                magnifyBase: $magnifyBase,
                minZoom: minZoom,
                maxZoom: maxZoom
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
            Button(action: dismiss) {
                Image(systemName: "xmark.circle.fill")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("关闭")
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

    @ViewBuilder
    private func imageStage(in size: CGSize, chromeHeight: CGFloat, interactive: Bool) -> some View {
        let available = CGSize(
            width: max(size.width - (isSlideshow ? 0 : 32), 1),
            height: max(size.height - chromeHeight, 1)
        )
        ZStack {
            if let image, loadedURL == item?.url {
                let fitted = Self.fittedSize(for: image.size, in: available)
                let display = CGSize(width: fitted.width * zoom, height: fitted.height * zoom)
                let pixelW = max(image.size.width, 1)
                let pixelH = max(image.size.height, 1)
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: display.width, height: display.height)
                    .overlay {
                        Rectangle()
                            .strokeBorder(
                                isSlideshow ? Color.white.opacity(0.4) : Color.primary.opacity(0.2),
                                lineWidth: 1
                            )
                    }
                    .offset(pan)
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
                    .id(item?.id)
            } else {
                ProgressView()
                    .controlSize(.large)
                    .tint(isSlideshow ? .white : .secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.12), value: item?.id)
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

    private func dismiss() {
        isPlaying = false
        isSlideshow = false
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
        guard let url = item?.url else {
            image = nil
            loadedURL = nil
            return
        }
        loadedURL = nil
        let loaded = await Task.detached(priority: .userInitiated) {
            ImageLoader.imageForPixelMeasure(at: url)
        }.value
        image = loaded
        loadedURL = url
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
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(zoom: $zoom, magnifyBase: $magnifyBase, minZoom: minZoom, maxZoom: maxZoom)
    }

    final class Coordinator {
        var zoom: Binding<CGFloat>
        var magnifyBase: Binding<CGFloat>
        var minZoom: CGFloat
        var maxZoom: CGFloat
        private var monitor: Any?

        init(
            zoom: Binding<CGFloat>,
            magnifyBase: Binding<CGFloat>,
            minZoom: CGFloat,
            maxZoom: CGFloat
        ) {
            self.zoom = zoom
            self.magnifyBase = magnifyBase
            self.minZoom = minZoom
            self.maxZoom = maxZoom
        }

        func install() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self else { return event }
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
            isRenaming: isRenaming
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
            isRenaming: @escaping () -> Bool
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
