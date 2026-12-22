import SwiftUI
import AppKit

struct ContentView: View {
    @Environment(ImageSortStore.self) private var store
    @Environment(\.undoManager) private var undoManager
    @State private var isQuickLooking = false
    @State private var isSlideshow = false
    @State private var isSlideshowPlaying = false
    @State private var isCropping = false
    @State private var dismissAfterCrop = false
    @State private var cropCommitToken = 0
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
        } detail: {
            DetailContentView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .toolbar(isSlideshow ? .hidden : .automatic)
                .toolbar {
                    MainToolbarContent(onStartSlideshow: startSlideshow)
                }
                .overlay {
                    if isQuickLooking {
                        QuickLookOverlay(
                            isPresented: $isQuickLooking,
                            isSlideshow: $isSlideshow,
                            isPlaying: $isSlideshowPlaying,
                            isCropping: $isCropping,
                            dismissAfterCrop: $dismissAfterCrop,
                            cropCommitToken: cropCommitToken,
                            onStep: stepQuickLook
                        )
                        .environment(store)
                        .transition(.opacity)
                    }
                }
        }
        .navigationSplitViewStyle(.balanced)
        .navigationTitle(store.folderURL?.lastPathComponent ?? "PicSort")
        .onChange(of: isSlideshow) { _, on in
            columnVisibility = on ? .detailOnly : .all
        }
        .background(
            QuickLookKeyMonitor(
                isPresented: $isQuickLooking,
                isSlideshow: $isSlideshow,
                isPlaying: $isSlideshowPlaying,
                canPresent: { store.focusedItem != nil || !store.displayedItems.isEmpty },
                ensureFocus: {
                    if store.focusedItem == nil, let first = store.displayedItems.first {
                        store.selectSingle(first.id)
                    }
                },
                step: stepQuickLook,
                onBeginRename: {
                    guard !isQuickLooking else { return }
                    store.beginInlineRename()
                },
                onCancelRename: {
                    store.cancelInlineRename()
                },
                isRenaming: { store.inlineRenameID != nil },
                isCropping: { isCropping },
                onCancelCrop: {
                    let shouldDismiss = dismissAfterCrop
                    isCropping = false
                    dismissAfterCrop = false
                    if shouldDismiss {
                        isQuickLooking = false
                        isSlideshow = false
                        isSlideshowPlaying = false
                    }
                },
                onCommitCrop: {
                    cropCommitToken &+= 1
                }
            )
        )
        .animation(.easeOut(duration: 0.15), value: isQuickLooking)
        .modifier(ContentSheetsAndAlerts())
        .onKeyPress(keys: [.init("a")], phases: .down) { keyPress in
            if keyPress.modifiers.contains(.command) {
                store.selectAll()
                return .handled
            }
            return .ignored
        }
        .onKeyPress(.delete, phases: .down) { _ in
            guard !isQuickLooking else { return .ignored }
            guard store.canDeleteSelection else { return .ignored }
            store.deleteSelection()
            return .handled
        }
        .onKeyPress(.deleteForward, phases: .down) { _ in
            guard !isQuickLooking else { return .ignored }
            guard store.canDeleteSelection else { return .ignored }
            store.deleteSelection()
            return .handled
        }
        .onChange(of: store.focusedID) { _, _ in
            if isQuickLooking, store.focusedItem == nil, store.displayedItems.isEmpty {
                isQuickLooking = false
                isSlideshow = false
                isSlideshowPlaying = false
                isCropping = false
                dismissAfterCrop = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .picSortStartSlideshow)) { _ in
            startSlideshow()
        }
        .onReceive(NotificationCenter.default.publisher(for: .picSortStartCrop)) { notification in
            let itemID = notification.object as? UUID
            startCrop(itemID: itemID)
        }
        .onAppear {
            store.undoManager = undoManager
        }
        .onChange(of: undoManager) { _, newValue in
            store.undoManager = newValue
        }
    }

    /// Move focus within the current pool only — never reorders.
    private func stepQuickLook(_ delta: Int, wrap: Bool) {
        let items = store.displayedItems
        guard !items.isEmpty else { return }
        let currentID = store.focusedID ?? store.selectedIDs.first
        let index: Int
        if let currentID, let i = items.firstIndex(where: { $0.id == currentID }) {
            index = i
        } else {
            index = 0
        }
        let next: Int
        if wrap {
            let count = items.count
            next = ((index + delta) % count + count) % count
        } else {
            next = min(max(index + delta, 0), items.count - 1)
        }
        store.selectSingle(items[next].id)
    }

    private func startSlideshow() {
        guard !store.displayedItems.isEmpty else { return }
        if store.focusedItem == nil, let first = store.displayedItems.first {
            store.selectSingle(first.id)
        }
        isCropping = false
        dismissAfterCrop = false
        isQuickLooking = true
        isSlideshow = true
        isSlideshowPlaying = true
    }

    private func startCrop(itemID: UUID? = nil) {
        if let itemID, store.itemMap[itemID] != nil {
            store.selectSingle(itemID)
        } else if store.focusedItem == nil, let first = store.displayedItems.first {
            store.selectSingle(first.id)
        }
        guard store.focusedItem != nil else { return }
        dismissAfterCrop = !isQuickLooking
        isSlideshow = false
        isSlideshowPlaying = false
        isQuickLooking = true
        isCropping = true
    }

}

private struct ContentSheetsAndAlerts: ViewModifier {
    @Environment(ImageSortStore.self) private var store

    func body(content: Content) -> some View {
        @Bindable var store = store
        content
            .sheet(isPresented: $store.showRenameConfirm) {
                RenameConfirmSheet()
                    .environment(store)
            }
            .sheet(isPresented: $store.showConvertConfirm) {
                ConvertConfirmSheet()
                    .environment(store)
            }
            .sheet(isPresented: $store.showCropConfirm) {
                EdgeCropConfirmSheet()
                    .environment(store)
            }
            .sheet(isPresented: $store.showConvertResult) {
                ConvertResultSheet()
                    .environment(store)
            }
    }
}

private struct DetailContentView: View {
    @Environment(ImageSortStore.self) private var store
    @State private var hasMountedList = false
    @State private var hasMountedGrid = false

    var body: some View {
        Group {
            if store.items.isEmpty {
                EmptyStateView()
            } else {
                VStack(spacing: 0) {
                    GroupStripView()
                    Divider()
                    Group {
                        if store.displayedItems.isEmpty {
                            ContentUnavailableView(
                                store.activeGroupID == nil ? "未分组为空" : "此组暂无图片",
                                systemImage: "photo.on.rectangle",
                                description: Text(store.activeGroupID == nil
                                    ? "图片都在暂存组里，或从组中移出到这里"
                                    : "把图片拖到上方组标签，或选中后点「选中项加入」")
                            )
                        } else {
                            ZStack {
                                if hasMountedList || store.viewMode == .list {
                                    ListSortView()
                                        .opacity(store.viewMode == .list ? 1 : 0)
                                        .allowsHitTesting(store.viewMode == .list)
                                        .accessibilityHidden(store.viewMode != .list)
                                }
                                if hasMountedGrid || store.viewMode == .thumbnail {
                                    ThumbnailSortView()
                                        .opacity(store.viewMode == .thumbnail ? 1 : 0)
                                        .allowsHitTesting(store.viewMode == .thumbnail)
                                        .accessibilityHidden(store.viewMode != .thumbnail)
                                }
                            }
                            .transaction { $0.animation = nil }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onAppear {
            markViewModeMounted(store.viewMode)
        }
        .onChange(of: store.viewMode) { _, mode in
            markViewModeMounted(mode)
        }
    }

    private func markViewModeMounted(_ mode: ViewMode) {
        switch mode {
        case .list: hasMountedList = true
        case .thumbnail: hasMountedGrid = true
        }
    }
}

private struct SidebarView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarModeTabBar()
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 8)

            Divider()

            SidebarFormsContainer()

            SidebarStatusMessage()

            Divider()

            SidebarBottomActions()
        }
        .navigationSplitViewColumnWidth(min: 248, ideal: 268, max: 320)
    }
}

private struct SidebarModeTabBar: View {
    @Environment(ImageSortStore.self) private var store

    var body: some View {
        @Bindable var store = store
        AppModeSegmentedControl(selection: $store.appMode)
    }
}

private struct SidebarFormsContainer: View {
    @Environment(ImageSortStore.self) private var store

    var body: some View {
        SidebarFormsHost(activeMode: store.appMode, store: store)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SidebarFormsHost: NSViewRepresentable {
    let activeMode: AppMode
    let store: ImageSortStore

    final class ContainerView: NSView {
        var hostViews: [AppMode: NSHostingView<AnyView>] = [:]
        var activeMode: AppMode?

        override var isFlipped: Bool { true }

        override func resizeSubviews(withOldSize oldSize: NSSize) {
            for view in hostViews.values {
                view.frame = bounds
            }
        }

        func installIfNeeded(mode: AppMode, store: ImageSortStore) {
            guard hostViews[mode] == nil else { return }
            let hosting = NSHostingView(
                rootView: AnyView(SidebarFormView(mode: mode).environment(store))
            )
            hosting.sizingOptions = []
            hosting.translatesAutoresizingMaskIntoConstraints = true
            hosting.autoresizingMask = [.width, .height]
            hosting.frame = bounds
            hosting.isHidden = (mode != activeMode)
            addSubview(hosting)
            hostViews[mode] = hosting
        }

        func setActiveMode(_ mode: AppMode, store: ImageSortStore) {
            guard activeMode != mode else { return }
            activeMode = mode
            installIfNeeded(mode: mode, store: store)
            for (m, view) in hostViews {
                let shouldHide = (m != mode)
                if view.isHidden != shouldHide {
                    view.isHidden = shouldHide
                }
            }
        }
    }

    func makeNSView(context: Context) -> ContainerView {
        let container = ContainerView()
        container.setActiveMode(activeMode, store: store)
        for mode in AppMode.allCases where mode != activeMode {
            container.installIfNeeded(mode: mode, store: store)
        }
        return container
    }

    func updateNSView(_ container: ContainerView, context: Context) {
        container.setActiveMode(activeMode, store: store)
    }
}

private struct SidebarStatusMessage: View {
    @Environment(ImageSortStore.self) private var store

    var body: some View {
        if store.lastMessage != nil || store.canUndoDelete {
            Divider()
            HStack(alignment: .center, spacing: 8) {
                if let message = store.lastMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Spacer(minLength: 0)
                }
                if store.canUndoDelete {
                    Button("撤销") {
                        store.undoLastDelete()
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.accentColor)
                    .help("恢复最近移到废纸篓的文件 (⌘Z)")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }
}

private struct SidebarFormView: View {
    let mode: AppMode
    @Environment(ImageSortStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                if let folder = store.folderURL {
                    Text(folder.path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(folder.path)
                } else {
                    Text("未选择文件夹")
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    Button {
                        store.openFolder()
                    } label: {
                        Label("打开…", systemImage: "folder.badge.plus")
                            .frame(maxWidth: .infinity)
                    }
                    .help("打开包含图片的文件夹")

                    Button {
                        store.revealFolderInFinder()
                    } label: {
                        Label("Finder", systemImage: "arrow.up.right.square")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(store.folderURL == nil)
                    .help("在 Finder 中打开当前文件夹")
                }
                .buttonStyle(.bordered)
            }

            if !store.recentFolders.isEmpty {
                Section {
                    VStack(spacing: 1) {
                        ForEach(store.recentFolders.prefix(ImageSortStore.sidebarRecentLimit), id: \.path) { url in
                            Button {
                                store.loadFolder(url)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "folder")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text(url.lastPathComponent)
                                        .font(.callout)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .foregroundStyle(.primary)
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 3)
                                .padding(.horizontal, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .hoverFeedback(cornerRadius: 5, fillOpacity: 0.08)
                            .help(url.path)
                            .contextMenu {
                                Button("打开") { store.loadFolder(url) }
                                Button("从历史中移除", role: .destructive) {
                                    store.removeRecentFolder(url)
                                }
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                } header: {
                    HStack {
                        Text("最近")
                        Spacer()
                        Button("清除") {
                            store.clearRecentFolders()
                        }
                        .font(.caption)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                }
            }

            Section("缩略图") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("每行")
                    Picker("每行", selection: $store.thumbnailColumnsPerRow) {
                        ForEach([2, 3, 4, 5, 6, 8, 10, 12], id: \.self) { count in
                            Text("\(count)").tag(count)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                Picker("比例", selection: $store.thumbnailAspect) {
                    ForEach(ThumbnailAspect.allCases) { aspect in
                        Text(aspect.title).tag(aspect)
                    }
                }
                Picker("显示", selection: $store.thumbnailFitMode) {
                    ForEach(ThumbnailFitMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            switch mode {
            case .sort:
                sortSidebarSections
            case .convert:
                convertSidebarSections
            case .edgeCrop:
                edgeCropSidebarSections
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .controlSize(.small)
    }

    private var activePrefixBinding: Binding<String> {
        Binding(get: { store.activeNamePrefix }, set: { store.activeNamePrefix = $0 })
    }

    private var activeSuffixBinding: Binding<String> {
        Binding(get: { store.activeNameSuffix }, set: { store.activeNameSuffix = $0 })
    }

    private var activeUsePrefixBinding: Binding<Bool> {
        Binding(get: { store.activeUsePrefix }, set: { store.activeUsePrefix = $0 })
    }

    private var activeUseSuffixBinding: Binding<Bool> {
        Binding(get: { store.activeUseSuffix }, set: { store.activeUseSuffix = $0 })
    }

    private var activeFindBinding: Binding<String> {
        Binding(get: { store.activeFindText }, set: { store.activeFindText = $0 })
    }

    private var activeReplaceBinding: Binding<String> {
        Binding(get: { store.activeReplaceText }, set: { store.activeReplaceText = $0 })
    }

    private var activeRegexBinding: Binding<Bool> {
        Binding(get: { store.activeUseRegex }, set: { store.activeUseRegex = $0 })
    }

    private var activePatternBinding: Binding<RenamePattern> {
        Binding(get: { store.activeRenamePattern }, set: { store.activeRenamePattern = $0 })
    }

    private var activeStartBinding: Binding<Int> {
        Binding(get: { store.activeStartIndex }, set: { store.activeStartIndex = $0 })
    }

    private var activePadBinding: Binding<Int> {
        Binding(get: { store.activePadWidth }, set: { store.activePadWidth = $0 })
    }

    @ViewBuilder
    private var sortSidebarSections: some View {
        Section {
            TextField("查找", text: activeFindBinding, prompt: Text(store.activeUseRegex ? "正则表达式" : "要替换的文字"))
            TextField(
                "替换为",
                text: activeReplaceBinding,
                prompt: Text(store.activeUseRegex ? "$1、$2…" : "可用 {name}")
            )
            Toggle("正则表达式", isOn: activeRegexBinding)
            if let regexError = store.activeRegexError {
                Text(regexError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            if let preview = store.activeRenamePreview {
                VStack(alignment: .leading, spacing: 2) {
                    Text("实时预览")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(preview.from)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("→ \(preview.to)")
                        .font(.caption.monospaced())
                        .foregroundStyle(preview.from == preview.to ? Color.secondary : Color.accentColor)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                .help("随查找、替换、前缀、后缀即时更新；列表中也会显示新文件名")
            }
            Toggle("添加前缀", isOn: activeUsePrefixBinding)
            if store.activeUsePrefix {
                TextField("前缀", text: activePrefixBinding, prompt: Text(store.activeUseRegex ? "前缀" : "可用 {name}"))
            }
            Toggle("添加后缀", isOn: activeUseSuffixBinding)
            if store.activeUseSuffix {
                TextField("后缀", text: activeSuffixBinding, prompt: Text(store.activeUseRegex ? "后缀" : "可用 {name}"))
            }
            Picker("样式", selection: activePatternBinding) {
                ForEach(RenamePattern.allCases) { pattern in
                    Text(pattern.title).tag(pattern)
                }
            }
            if store.activeFindText.isEmpty, store.activeRenamePattern == .padded {
                Stepper(value: activePadBinding, in: 1...8) {
                    LabeledContent("位数") {
                        Text("\(store.activePadWidth)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if store.activeFindText.isEmpty, store.activeRenamePattern.usesNumbering {
                Stepper(value: activeStartBinding, in: 0...99999) {
                    LabeledContent("起始") {
                        Text("\(store.activeStartIndex)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text(store.activeGroup.map { "命名 · \($0.name)" } ?? (store.groups.isEmpty ? "命名" : "命名 · 未分组"))
        } footer: {
            Text(renameNamingFooter)
                .font(.caption)
        }
    }

    private var renameNamingFooter: String {
        if store.activeUseRegex {
            return "正则即时改原文件名。查找可用 () [] 等分组和字符类；替换为可用 $1、$2、${1}。前缀、后缀可用 {name}。"
        }
        if !store.activeFindText.isEmpty {
            return "已填写查找时，结果为前缀 + 替换后的原文件名 + 后缀。非正则时「替换为」可用 {name}。"
        }
        return "非正则时，前缀、后缀和「替换为」可用 {name} 表示原文件名。样式选「原文件名」时结果为前缀 + 名字 + 后缀。"
    }

    @ViewBuilder
    private var convertSidebarSections: some View {
        @Bindable var store = store
        Section("目标格式") {
            Picker("格式", selection: $store.convertFormat) {
                ForEach(ConvertOutputFormat.allCases) { format in
                    Text(format.title).tag(format)
                }
            }

            if store.convertFormat.supportsQuality {
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent("质量") {
                        Text("\(Int((store.convertQuality * 100).rounded()))%")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(
                        value: Binding(
                            get: { store.convertQuality },
                            set: { store.convertQuality = (min(max($0, 0.1), 1.0) * 20).rounded() / 20 }
                        ),
                        in: 0.1...1.0
                    )
                }
            }
        }

        Section {
            Picker("模式", selection: $store.convertResizeMode) {
                ForEach(ConvertResizeMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if store.convertResizeMode == .percent {
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent("缩放") {
                        Text("\(store.convertResizePercent)%")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(
                        value: Binding(
                            get: { Double(store.convertResizePercent) },
                            set: { store.convertResizePercent = Int($0.rounded()) }
                        ),
                        in: 1...100
                    )
                }
            } else if store.convertResizeMode == .max {
                LabeledContent("最大宽") {
                    HStack(spacing: 4) {
                        TextField("不限", value: $store.convertMaxWidth, format: .number)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 68)
                        Text("px")
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent("最大高") {
                    HStack(spacing: 4) {
                        TextField("不限", value: $store.convertMaxHeight, format: .number)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 68)
                        Text("px")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("输出尺寸")
        } footer: {
            if store.convertResizeMode == .percent {
                Text("按原图等比缩小，不放大。")
                    .font(.caption)
            } else if store.convertResizeMode == .max {
                Text("宽/高为上限，等比缩小；0 表示该边不限制。")
                    .font(.caption)
            }
        }

        Section {
            Picker("位置", selection: $store.convertDestination) {
                ForEach(ConvertOutputDestination.allCases) { dest in
                    Text(dest.title).tag(dest)
                }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()

            if store.convertDestination == .customFolder {
                if let url = store.convertCustomFolderURL {
                    Text(url.path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .truncationMode(.middle)
                }
                Button("选择文件夹…") {
                    store.chooseConvertCustomFolder()
                }
            }
        } header: {
            Text("输出位置")
        } footer: {
            VStack(alignment: .leading, spacing: 2) {
                if store.convertDestination != .customFolder {
                    Text(store.convertDestinationDescription)
                }
                Text("保留原文件名，只改扩展名；冲突时自动加 _1、_2…")
            }
            .font(.caption)
        }
    }

    @ViewBuilder
    private var edgeCropSidebarSections: some View {
        @Bindable var store = store
        Section {
            LabeledContent("处理范围") {
                Text(store.selectedIDs.isEmpty
                     ? "当前池全部 \(store.displayedItems.count) 张"
                     : "已选中 \(store.selectedIDs.count) 张")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("保存方式")
                Picker("保存方式", selection: $store.edgeCropOutputMode) {
                    ForEach(EdgeCropOutputMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        } header: {
            Text("边缘裁切")
        } footer: {
            Text(
                store.edgeCropOutputMode == .replaceOriginal
                    ? "点击左下角「执行裁切」打开量取窗口：放大边缘看像素，填写上下左右，确认后批量替换原文件。不做格式转换。"
                    : "点击左下角「执行裁切」打开量取窗口：放大边缘看像素，填写上下左右，确认后在原目录生成 _cropped 新文件。不做格式转换。"
            )
            .font(.caption)
        }
    }
}

private struct SidebarBottomActions: View {
    @Environment(ImageSortStore.self) private var store

    var body: some View {
        VStack(spacing: 8) {
            if store.isConverting {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("处理中 \(store.convertProgress.done)/\(store.convertProgress.total)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
            }

            if store.isSortMode, !store.selectedIDs.isEmpty {
                Button {
                    store.prepareExecute(scope: .selection)
                } label: {
                    Label("重命名选中 (\(store.selectedIDs.count))", systemImage: "pencil")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(store.items.isEmpty)
                .help("仅按当前命名规则重命名选中的条目")
            }

            if store.isSortMode, let activeGroup = store.activeGroup, !activeGroup.itemIDs.isEmpty {
                Button {
                    store.prepareExecute(scope: .group(activeGroup.id))
                } label: {
                    Label("重命名「\(activeGroup.name)」(\(activeGroup.itemIDs.count))", systemImage: "square.stack")
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .help("仅按「\(activeGroup.name)」的命名规则重命名该组内文件")
            }

            if store.appMode == .convert, !store.selectedIDs.isEmpty {
                Button {
                    store.prepareConvert(scope: .selection)
                } label: {
                    Label("转换选中 (\(store.selectedIDs.count))", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(!store.canConvert)
                .help("仅转换当前选中的图片")
            }

            runActionButton
        }
        .padding(12)
    }

    private var runActionButton: some View {
        let mode = store.appMode
        let title: String
        let helpText: String
        let isEnabled: Bool
        switch mode {
        case .sort:
            title = "执行重命名"
            helpText = "按当前顺序写入新文件名"
            isEnabled = store.canExecute
        case .convert:
            title = "执行转换"
            helpText = "转换当前池全部图片"
            isEnabled = store.canConvert
        case .edgeCrop:
            title = "执行裁切"
            helpText = store.edgeCropOutputMode == .replaceOriginal
                ? "打开量取窗口，设置边缘后替换原文件"
                : "打开量取窗口，设置边缘后生成新文件"
            isEnabled = store.canEdgeCrop
        }
        return Button {
            switch store.appMode {
            case .sort:
                store.prepareExecute()
            case .convert:
                store.prepareConvert(scope: .allDisplayed)
            case .edgeCrop:
                store.prepareEdgeCrop(
                    scope: store.selectedIDs.isEmpty ? .allDisplayed : .selection
                )
            }
        } label: {
            Label(title, systemImage: "checkmark.circle.fill")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(.green)
        .controlSize(.large)
        .disabled(!isEnabled)
        .keyboardShortcut(.return, modifiers: .command)
        .help(helpText)
    }
}

private struct EmptyStateView: View {
    @Environment(ImageSortStore.self) private var store

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(.secondary)
            Text("打开一个包含图片的文件夹")
                .font(.title2)
            Text("拖动或用按钮调整顺序，确认后再统一重命名。")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("打开文件夹…") {
                store.openFolder()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut("o", modifiers: .command)

            if !store.recentFolders.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("最近打开")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Button("清除") {
                            store.clearRecentFolders()
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.tertiary)
                        .font(.caption)
                    }

                    ForEach(store.recentFolders.prefix(ImageSortStore.sidebarRecentLimit), id: \.path) { url in
                        RecentFolderRow(url: url) {
                            store.loadFolder(url)
                        }
                    }
                }
                .frame(width: 360)
                .padding(.top, 8)
            }
        }
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

}

private struct AppModeSegmentedControl: NSViewRepresentable {
    @Binding var selection: AppMode

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: $selection)
    }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let modes = AppMode.allCases
        let control = NSSegmentedControl(
            labels: modes.map(\.title),
            trackingMode: .selectOne,
            target: context.coordinator,
            action: #selector(Coordinator.changed(_:))
        )
        control.segmentStyle = .automatic
        #if compiler(>=6.4)
        if #available(macOS 27.0, *) {
            control.role = .tabs
        }
        #endif
        control.segmentDistribution = .fillEqually
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if let idx = modes.firstIndex(of: selection) {
            control.selectedSegment = idx
        }
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.selection = $selection
        if let idx = AppMode.allCases.firstIndex(of: selection),
           control.selectedSegment != idx {
            control.selectedSegment = idx
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context) -> CGSize? {
        let intrinsic = nsView.intrinsicContentSize
        guard let width = proposal.width, width.isFinite, width > 0 else { return intrinsic }
        return CGSize(width: width, height: intrinsic.height)
    }

    final class Coordinator: NSObject {
        var selection: Binding<AppMode>

        init(selection: Binding<AppMode>) {
            self.selection = selection
        }

        @objc func changed(_ sender: NSSegmentedControl) {
            let modes = AppMode.allCases
            guard sender.selectedSegment >= 0, sender.selectedSegment < modes.count else { return }
            let next = modes[sender.selectedSegment]
            guard selection.wrappedValue != next else { return }
            var transaction = Transaction()
            transaction.animation = nil
            withTransaction(transaction) {
                selection.wrappedValue = next
            }
        }
    }
}

private struct RecentFolderRow: View {
    let url: URL
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .foregroundStyle(.secondary)
                Text(url.lastPathComponent)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(url.path)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.primary.opacity(isHovered ? 0.12 : 0.05))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.primary.opacity(isHovered ? 0.18 : 0), lineWidth: 1)
        }
        .pointingHandCursor($isHovered)
        .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

private struct MainToolbarContent: ToolbarContent {
    @Environment(ImageSortStore.self) private var store
    let onStartSlideshow: () -> Void

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            ViewModeToolbarPicker()
            SortKeyToolbarPicker()
            SortDirectionToolbarButton()
        }

        ToolbarItem(placement: .primaryAction) {
            SlideshowToolbarButton(action: onStartSlideshow)
        }

        if #available(macOS 26.0, *) {
            ToolbarSpacer(.fixed, placement: .primaryAction)
        } else {
            ToolbarItem(placement: .primaryAction) {
                Divider()
                    .frame(height: 16)
            }
        }

        ToolbarItemGroup(placement: .primaryAction) {
            SortOrderToolbarButton(title: "置顶", systemImage: "arrow.up.to.line", helpText: "置顶选中项") {
                store.moveSelectionToTop()
            }
            SortOrderToolbarButton(title: "上移", systemImage: "arrow.up", helpText: "上移选中项") {
                store.moveSelectionUp()
            }
            SortOrderToolbarButton(title: "下移", systemImage: "arrow.down", helpText: "下移选中项") {
                store.moveSelectionDown()
            }
            SortOrderToolbarButton(title: "置底", systemImage: "arrow.down.to.line", helpText: "置底选中项") {
                store.moveSelectionToBottom()
            }
            DeleteToolbarButton()
            ResetOrderToolbarButton()
        }
    }
}

private struct ViewModeToolbarPicker: View {
    @Environment(ImageSortStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Picker("视图", selection: $store.viewMode) {
            ForEach(ViewMode.allCases) { mode in
                Image(systemName: mode.systemImage)
                    .help(mode.title)
                    .tag(mode)
            }
        }
        .pickerStyle(.segmented)
    }
}

private struct SortKeyToolbarPicker: View {
    @Environment(ImageSortStore.self) private var store

    var body: some View {
        Picker(
            "排序",
            selection: Binding(
                get: { store.fileSortKey },
                set: { store.setFileSortKey($0) }
            )
        ) {
            ForEach(FileSortKey.allCases) { key in
                Text(key.title).tag(key)
            }
        }
        .pickerStyle(.menu)
        .help("按属性排列当前池")
        .disabled(store.displayedItems.isEmpty)
    }
}

private struct SortDirectionToolbarButton: View {
    @Environment(ImageSortStore.self) private var store

    var body: some View {
        Button {
            store.toggleFileSortDirection()
        } label: {
            Label(
                store.fileSortAscending ? "升序" : "降序",
                systemImage: store.fileSortAscending ? "arrow.up" : "arrow.down"
            )
        }
        .help(store.fileSortAscending ? "当前升序，点击切换为降序" : "当前降序，点击切换为升序")
        .disabled(store.displayedItems.isEmpty)
    }
}

private struct SlideshowToolbarButton: View {
    @Environment(ImageSortStore.self) private var store
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("幻灯片", systemImage: "play.rectangle")
        }
        .disabled(store.displayedItems.isEmpty)
        .help("按当前顺序播放幻灯片")
    }
}

private struct SortOrderToolbarButton: View {
    @Environment(ImageSortStore.self) private var store
    let title: String
    let systemImage: String
    let helpText: String
    let action: () -> Void

    var body: some View {
        NativeToolbarIconButton(
            title: title,
            systemImage: systemImage,
            helpText: helpText,
            isEnabled: store.isSortMode && !store.selectedIDs.isEmpty,
            action: action
        )
    }
}

private struct DeleteToolbarButton: View {
    @Environment(ImageSortStore.self) private var store

    var body: some View {
        NativeToolbarIconButton(
            title: "删除",
            systemImage: "trash",
            helpText: "将选中文件移到废纸篓",
            isEnabled: store.canDeleteSelection,
            action: { store.deleteSelection() }
        )
    }
}

private struct ResetOrderToolbarButton: View {
    @Environment(ImageSortStore.self) private var store

    var body: some View {
        NativeToolbarIconButton(
            title: "恢复顺序",
            systemImage: "arrow.uturn.backward",
            helpText: "恢复到打开时的顺序",
            isEnabled: store.isSortMode && store.isDirty,
            action: { store.resetOrder() }
        )
    }
}

/// AppKit-backed toolbar icon button whose `isEnabled` toggles directly on `NSButton`
/// without triggering SwiftUI `ToolbarBridge` `makeGroupItem` rebuilds on macOS 27.
private struct NativeToolbarIconButton: NSViewRepresentable {
    let title: String
    let systemImage: String
    let helpText: String
    let isEnabled: Bool
    let action: () -> Void

    final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func clicked() { action() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    /// Prevents `NSToolbar.validateVisibleItems` from resetting `isEnabled` back to `true`
    /// while still avoiding SwiftUI `.disabled()` toolbar preference rebuilds.
    final class ToolbarIconButton: NSButton {
        var isActionEnabled: Bool = true {
            didSet { super.isEnabled = isActionEnabled }
        }

        override var isEnabled: Bool {
            get { super.isEnabled && isActionEnabled }
            set { super.isEnabled = newValue && isActionEnabled }
        }
    }

    func makeNSView(context: Context) -> ToolbarIconButton {
        let image = NSImage(systemSymbolName: systemImage, accessibilityDescription: title) ?? NSImage()
        let button = ToolbarIconButton(image: image, target: context.coordinator, action: #selector(Coordinator.clicked))
        button.bezelStyle = .toolbar
        button.isBordered = true
        button.title = ""
        button.imagePosition = .imageOnly
        button.toolTip = helpText
        button.isActionEnabled = isEnabled
        button.setAccessibilityLabel(title)
        return button
    }

    func updateNSView(_ button: ToolbarIconButton, context: Context) {
        context.coordinator.action = action
        if button.isActionEnabled != isEnabled {
            button.isActionEnabled = isEnabled
        }
    }
}
