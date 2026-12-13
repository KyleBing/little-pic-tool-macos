import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject private var store: ImageSortStore
    @State private var isQuickLooking = false
    @State private var isSlideshow = false
    @State private var isSlideshowPlaying = false
    @State private var hoveredRecentPath: String?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
        } detail: {
            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .toolbar(isSlideshow ? .hidden : .automatic)
                .toolbar { toolbarContent }
                .overlay {
                    if isQuickLooking {
                        QuickLookOverlay(
                            isPresented: $isQuickLooking,
                            isSlideshow: $isSlideshow,
                            isPlaying: $isSlideshowPlaying,
                            onStep: stepQuickLook
                        )
                        .environmentObject(store)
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
                isRenaming: { store.inlineRenameID != nil }
            )
        )
        .animation(.easeOut(duration: 0.15), value: isQuickLooking)
        .alert("确认重命名", isPresented: $store.showRenameConfirm) {
            Button("取消", role: .cancel) {}
            Button("执行", role: .destructive) {
                store.executeRename()
            }
        } message: {
            Text(confirmMessage)
        }
        .alert("移到废纸篓", isPresented: $store.showDeleteConfirm) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                store.deleteSelection()
            }
        } message: {
            Text(deleteConfirmMessage)
        }
        .sheet(isPresented: $store.showConvertConfirm) {
            ConvertConfirmSheet()
                .environmentObject(store)
        }
        .sheet(isPresented: $store.showCropConfirm) {
            EdgeCropConfirmSheet()
                .environmentObject(store)
        }
        .sheet(isPresented: $store.showConvertResult) {
            ConvertResultSheet()
                .environmentObject(store)
        }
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
            store.prepareDeleteSelection()
            return .handled
        }
        .onKeyPress(.deleteForward, phases: .down) { _ in
            guard !isQuickLooking else { return .ignored }
            guard store.canDeleteSelection else { return .ignored }
            store.prepareDeleteSelection()
            return .handled
        }
        .onChange(of: store.focusedID) { _, _ in
            if isQuickLooking, store.focusedItem == nil, store.displayedItems.isEmpty {
                isQuickLooking = false
                isSlideshow = false
                isSlideshowPlaying = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .picSortStartSlideshow)) { _ in
            startSlideshow()
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        if store.items.isEmpty {
            emptyState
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
                        switch store.viewMode {
                        case .list:
                            ListSortView()
                        case .thumbnail:
                            ThumbnailSortView()
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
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
        isQuickLooking = true
        isSlideshow = true
        isSlideshowPlaying = true
    }

    private var confirmMessage: String {
        let count = store.pendingPlan.count
        let samples = store.pendingPlan.prefix(5).map { "\($0.fromName) → \($0.toName)" }.joined(separator: "\n")
        let more = count > 5 ? "\n…共 \(count) 个文件" : ""
        return "将按当前顺序重命名 \(count) 个文件：\n\n\(samples)\(more)"
    }

    private var deleteConfirmMessage: String {
        let names = store.selectedItems.prefix(8).map(\.displayName)
        let more = store.selectedItems.count > 8 ? "\n…共 \(store.selectedItems.count) 个" : ""
        return "将把以下 \(store.selectedItems.count) 个文件移到废纸篓：\n\n\(names.joined(separator: "\n"))\(more)"
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            List {
                Section("文件夹") {
                    if let folder = store.folderURL {
                        Label(folder.path, systemImage: "folder.fill")
                            .lineLimit(3)
                            .font(.caption)
                            .foregroundStyle(.primary)
                    } else {
                        Text("未选择文件夹")
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        store.openFolder()
                    } label: {
                        Label("打开文件夹…", systemImage: "folder.badge.plus")
                    }
                    Button {
                        store.revealFolderInFinder()
                    } label: {
                        Label("在 Finder 中显示", systemImage: "arrow.up.right.square")
                    }
                    .disabled(store.folderURL == nil)
                    .help("在 Finder 中打开当前文件夹")
                }

                if !store.recentFolders.isEmpty {
                    Section {
                        ForEach(store.recentFolders.prefix(ImageSortStore.sidebarRecentLimit), id: \.path) { url in
                            Button {
                                store.loadFolder(url)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "folder")
                                        .foregroundStyle(.secondary)
                                    Text(url.lastPathComponent)
                                        .lineLimit(1)
                                        .foregroundStyle(.primary)
                                    Spacer(minLength: 0)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .onHover { hovering in
                                if hovering {
                                    hoveredRecentPath = url.path
                                    NSCursor.pointingHand.push()
                                } else if hoveredRecentPath == url.path {
                                    hoveredRecentPath = nil
                                    NSCursor.pop()
                                }
                            }
                            .listRowInsets(EdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8))
                            .listRowBackground(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.primary.opacity(hoveredRecentPath == url.path ? 0.12 : 0))
                                    .padding(.horizontal, 4)
                                    .animation(.easeOut(duration: 0.12), value: hoveredRecentPath == url.path)
                            )
                            .help(url.path)
                            .contextMenu {
                                Button("打开") { store.loadFolder(url) }
                                Button("从历史中移除", role: .destructive) {
                                    store.removeRecentFolder(url)
                                }
                            }
                        }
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
                    Stepper("每行：\(store.thumbnailColumnsPerRow)", value: $store.thumbnailColumnsPerRow, in: 2...12)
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

                switch store.appMode {
                case .sort:
                    sortSidebarSections
                case .convert:
                    convertSidebarSections
                case .edgeCrop:
                    edgeCropSidebarSections
                }
            }
            .listStyle(.sidebar)

            if let message = store.lastMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 220)
    }

    private var activePrefixBinding: Binding<String> {
        Binding(get: { store.activeNamePrefix }, set: { store.activeNamePrefix = $0 })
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
            TextField("前缀", text: activePrefixBinding)
                .textFieldStyle(.roundedBorder)
            Picker("样式", selection: activePatternBinding) {
                ForEach(RenamePattern.allCases) { pattern in
                    Text(pattern.title).tag(pattern)
                }
            }
            if store.activeRenamePattern == .padded {
                Stepper("位数：\(store.activePadWidth)", value: activePadBinding, in: 1...8)
            }
            Stepper("起始：\(store.activeStartIndex)", value: activeStartBinding, in: 0...99999)
        } header: {
            Text(store.activeGroup.map { "命名 · \($0.name)" } ?? "命名 · 未分组")
        }
    }

    @ViewBuilder
    private var convertSidebarSections: some View {
        Section("目标格式") {
            Picker("格式", selection: $store.convertFormat) {
                ForEach(ConvertOutputFormat.allCases) { format in
                    Text(format.title).tag(format)
                }
            }
            .pickerStyle(.menu)

            if store.convertFormat.supportsQuality {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("质量")
                        Spacer()
                        Text("\(Int((store.convertQuality * 100).rounded()))%")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(value: $store.convertQuality, in: 0.1...1.0, step: 0.05)
                }
            }
        }

        Section("输出尺寸") {
            Picker("模式", selection: $store.convertResizeMode) {
                ForEach(ConvertResizeMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            if store.convertResizeMode == .percent {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("缩放")
                        Spacer()
                        Text("\(store.convertResizePercent)%")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(
                        value: Binding(
                            get: { Double(store.convertResizePercent) },
                            set: { store.convertResizePercent = Int($0.rounded()) }
                        ),
                        in: 1...100,
                        step: 1
                    )
                    Text("按原图等比缩小，不放大")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            } else if store.convertResizeMode == .max {
                HStack {
                    Text("最大宽")
                    TextField("不限", value: $store.convertMaxWidth, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 72)
                    Text("px")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text("最大高")
                    TextField("不限", value: $store.convertMaxHeight, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 72)
                    Text("px")
                        .foregroundStyle(.secondary)
                }
                Text("宽/高为上限，等比缩小；0 表示该边不限制")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }

        Section("输出位置") {
            Picker("位置", selection: $store.convertDestination) {
                ForEach(ConvertOutputDestination.allCases) { dest in
                    Text(dest.title).tag(dest)
                }
            }
            .pickerStyle(.radioGroup)

            if store.convertDestination == .customFolder {
                if let url = store.convertCustomFolderURL {
                    Text(url.path)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                Button("选择文件夹…") {
                    store.chooseConvertCustomFolder()
                }
            } else {
                Text(store.convertDestinationDescription)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }

            Text("保留原文件名，只改扩展名；冲突时自动加 _1、_2…")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder
    private var edgeCropSidebarSections: some View {
        Section("边缘裁切") {
            Text("点工具栏「执行裁切」打开量取窗口：放大边缘看像素，填写上下左右，确认后批量替换原图。不做格式转换。")
                .font(.caption)
                .foregroundStyle(.secondary)
            if !store.selectedIDs.isEmpty {
                Text("当前将处理选中的 \(store.selectedIDs.count) 张")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            } else {
                Text("未选中时将处理当前池全部 \(store.displayedItems.count) 张")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var emptyState: some View {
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

extension ContentView {
    /// Native toolbar controls only — no custom frames, label styles, or chrome.
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Picker("功能", selection: $store.appMode) {
                ForEach(AppMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Picker("视图", selection: $store.viewMode) {
                ForEach(ViewMode.allCases) { mode in
                    Image(systemName: mode.systemImage)
                        .help(mode.title)
                        .tag(mode)
                }
            }
            .pickerStyle(.segmented)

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

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                startSlideshow()
            } label: {
                Label("幻灯片", systemImage: "play.rectangle")
            }
            .disabled(store.displayedItems.isEmpty)
            .help("按当前顺序播放幻灯片")

            switch store.appMode {
            case .sort:
                Button {
                    store.moveSelectionToTop()
                } label: {
                    Label("置顶", systemImage: "arrow.up.to.line")
                }
                .disabled(store.selectedIDs.isEmpty)
                .help("置顶选中项")

                Button {
                    store.moveSelectionUp()
                } label: {
                    Label("上移", systemImage: "arrow.up")
                }
                .disabled(store.selectedIDs.isEmpty)
                .help("上移选中项")

                Button {
                    store.moveSelectionDown()
                } label: {
                    Label("下移", systemImage: "arrow.down")
                }
                .disabled(store.selectedIDs.isEmpty)
                .help("下移选中项")

                Button {
                    store.moveSelectionToBottom()
                } label: {
                    Label("置底", systemImage: "arrow.down.to.line")
                }
                .disabled(store.selectedIDs.isEmpty)
                .help("置底选中项")

                Button {
                    store.prepareDeleteSelection()
                } label: {
                    Label("删除", systemImage: "trash")
                }
                .disabled(!store.canDeleteSelection)
                .help("将选中文件移到废纸篓")

                Button {
                    store.resetOrder()
                } label: {
                    Label("恢复顺序", systemImage: "arrow.uturn.backward")
                }
                .disabled(!store.isDirty)
                .help("恢复到打开时的顺序")

                Button {
                    store.prepareExecute()
                } label: {
                    Label("执行重命名", systemImage: "checkmark.circle")
                }
                .disabled(!store.canExecute)
                .keyboardShortcut(.return, modifiers: .command)
                .help("按当前顺序写入新文件名")

            case .convert:
                if store.isConverting {
                    ProgressView()
                    Text("\(store.convertProgress.done)/\(store.convertProgress.total)")
                        .monospacedDigit()
                }

                Button {
                    store.prepareConvert(scope: .selection)
                } label: {
                    Label(
                        store.selectedIDs.isEmpty ? "转换当前池" : "转换选中",
                        systemImage: "square.and.arrow.down"
                    )
                }
                .disabled(!store.canConvert)
                .help(store.selectedIDs.isEmpty ? "转换当前列表全部图片" : "转换选中图片")

                Button {
                    store.prepareConvert(scope: .allDisplayed)
                } label: {
                    Label("执行转换", systemImage: "checkmark.circle")
                }
                .disabled(!store.canConvert)
                .keyboardShortcut(.return, modifiers: .command)
                .help("转换当前池全部图片")

                Button {
                    store.prepareDeleteSelection()
                } label: {
                    Label("删除", systemImage: "trash")
                }
                .disabled(!store.canDeleteSelection)
                .help("将选中文件移到废纸篓")

            case .edgeCrop:
                if store.isConverting {
                    ProgressView()
                    Text("\(store.convertProgress.done)/\(store.convertProgress.total)")
                        .monospacedDigit()
                }

                Button {
                    store.prepareEdgeCrop(
                        scope: store.selectedIDs.isEmpty ? .allDisplayed : .selection
                    )
                } label: {
                    Label("执行裁切", systemImage: "checkmark.circle")
                }
                .disabled(!store.canEdgeCrop)
                .keyboardShortcut(.return, modifiers: .command)
                .help("打开量取窗口，设置边缘后替换原图")

                Button {
                    store.prepareDeleteSelection()
                } label: {
                    Label("删除", systemImage: "trash")
                }
                .disabled(!store.canDeleteSelection)
                .help("将选中文件移到废纸篓")
            }
        }
    }
}
