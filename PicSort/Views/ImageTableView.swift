import AppKit
import SwiftUI

/// AppKit table for smooth scrolling with many image thumbnails.
/// Wrapped in a tiny `View` so `@Observable` tracking works reliably across macOS 14+
/// without invalidating `ListSortView` when only table selection or sort mode changes.
struct ImageTableView: View {
    var store: ImageSortStore

    var body: some View {
        let isSortMode = store.isSortMode
        let _ = (
            store.displayedItems,
            store.activeGroupID,
            store.selectedIDs,
            store.plannedNames,
            store.inlineRenameID,
            store.thumbnailFitMode
        )
        ImageTableRepresentable(store: store, isSortMode: isSortMode)
    }
}

private struct ImageTableRepresentable: NSViewRepresentable {
    var store: ImageSortStore
    var isSortMode: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(store: store)
    }

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.wantsLayer = true

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .clear
        scrollView.autoresizingMask = [.width, .height]
        scrollView.translatesAutoresizingMaskIntoConstraints = true

        let table = NSTableView()
        table.delegate = context.coordinator
        table.dataSource = context.coordinator
        table.style = .inset
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.allowsColumnSelection = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.rowHeight = 48
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.headerView = nil
        table.target = context.coordinator
        table.doubleAction = nil
        table.registerForDraggedTypes([.string])
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        // Blue insertion line between rows while dragging.
        table.draggingDestinationFeedbackStyle = .regular
        table.autoresizingMask = [.width]

        let column = NSTableColumn(identifier: .init("main"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)

        scrollView.documentView = table
        scrollView.frame = container.bounds
        container.addSubview(scrollView)

        context.coordinator.tableView = table
        context.coordinator.scrollView = scrollView

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "重命名", action: #selector(Coordinator.renameSelection(_:)), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "裁切", action: #selector(Coordinator.cropSelection(_:)), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "置顶", action: #selector(Coordinator.moveTop(_:)), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "上移", action: #selector(Coordinator.moveUp(_:)), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "下移", action: #selector(Coordinator.moveDown(_:)), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "置底", action: #selector(Coordinator.moveBottom(_:)), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "用选中项新建分组", action: #selector(Coordinator.createGroupWithSelection(_:)), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "移到废纸篓", action: #selector(Coordinator.deleteSelection(_:)), keyEquivalent: ""))
        for item in menu.items { item.target = context.coordinator }
        table.menu = menu

        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        context.coordinator.store = store
        if let scrollView = context.coordinator.scrollView {
            scrollView.frame = container.bounds
            if let table = context.coordinator.tableView,
               let column = table.tableColumns.first {
                column.width = max(container.bounds.width - 24, 200)
            }
        }
        guard let table = context.coordinator.tableView else { return }

        let signature = store.displayedItems.map(\.id)
        let poolKey = store.activeGroupID
        let isSortMode = store.isSortMode
        let renameID = store.inlineRenameID

        let needsFullReload =
            signature != context.coordinator.lastIDs
            || poolKey != context.coordinator.lastPoolID

        var needsVisibleReload = false
        var needsInPlaceSubtitleUpdate = false
        if store.plannedNames != context.coordinator.plannedNames {
            context.coordinator.plannedNames = store.plannedNames
            needsInPlaceSubtitleUpdate = true
        }
        if isSortMode != context.coordinator.lastIsSortMode {
            context.coordinator.lastIsSortMode = isSortMode
            needsInPlaceSubtitleUpdate = true
        }
        if renameID != context.coordinator.lastRenameID {
            context.coordinator.lastRenameID = renameID
            needsVisibleReload = true
        }
        if store.thumbnailFitMode != context.coordinator.lastFitMode {
            context.coordinator.lastFitMode = store.thumbnailFitMode
            needsVisibleReload = true
        }

        // Paths or content revisions can change after inline rename / single-image crop without id list changing.
        let pathSignature = store.displayedItems.map { "\($0.url.path)|\($0.contentRevision)" }
        if pathSignature != context.coordinator.lastPaths {
            context.coordinator.lastPaths = pathSignature
            needsVisibleReload = true
        }

        if needsFullReload {
            let selected = store.selectedIDs
            context.coordinator.lastIDs = signature
            context.coordinator.lastPoolID = poolKey
            context.coordinator.lastPaths = pathSignature
            context.coordinator.plannedNames = store.plannedNames
            table.reloadData()
            context.coordinator.applySelection(selected, in: table)
            context.coordinator.reloadVisibleThumbnails()
        } else if needsVisibleReload {
            context.coordinator.reloadVisibleRows()
            if renameID != nil {
                context.coordinator.focusRenameFieldIfNeeded()
            }
        } else if needsInPlaceSubtitleUpdate {
            context.coordinator.updateVisibleRowsInPlace()
        } else if store.selectedIDs != context.coordinator.lastSelectedIDs {
            context.coordinator.applySelection(store.selectedIDs, in: table)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDelegate, NSTableViewDataSource, NSTextFieldDelegate {
        var store: ImageSortStore
        weak var tableView: NSTableView?
        weak var scrollView: NSScrollView?
        var lastIDs: [UUID] = []
        var lastPaths: [String] = []
        var lastPoolID: UUID?
        var lastSelectedIDs: Set<UUID> = []
        var plannedNames: [UUID: String] = [:]
        var lastFitMode: ThumbnailFitMode = .crop
        var lastIsSortMode: Bool = true
        var lastRenameID: UUID?
        private var isApplyingSelection = false
        /// Prefer a size that Grid (320) can also satisfy via cache reuse.
        private let thumbSize: CGFloat = 96

        init(store: ImageSortStore) {
            self.store = store
            self.lastFitMode = store.thumbnailFitMode
            self.lastIsSortMode = store.isSortMode
            self.lastRenameID = store.inlineRenameID
        }

        func numberOfRows(in tableView: NSTableView) -> Int {
            store.displayedItems.count
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let id = NSUserInterfaceItemIdentifier("ImageRow")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? ImageRowCell) ?? ImageRowCell()
            cell.identifier = id

            guard store.displayedItems.indices.contains(row) else { return cell }
            let item = store.displayedItems[row]
            let isRenaming = store.inlineRenameID == item.id
            cell.configure(
                index: row + 1,
                itemID: item.id,
                url: item.url,
                title: item.displayName,
                subtitle: plannedSubtitle(for: item),
                fitMode: store.thumbnailFitMode,
                isRenaming: isRenaming,
                renameText: isRenaming ? store.inlineRenameText : item.baseName,
                onTop: { [weak self] in self?.reorderSingle(item.id) { $0.moveSelectionToTop() } },
                onUp: { [weak self] in self?.reorderSingle(item.id) { $0.moveSelectionUp() } },
                onDown: { [weak self] in self?.reorderSingle(item.id) { $0.moveSelectionDown() } },
                onBottom: { [weak self] in self?.reorderSingle(item.id) { $0.moveSelectionToBottom() } },
                onRenameCommit: { [weak self] text in
                    guard let self else { return }
                    self.store.inlineRenameText = text
                    _ = self.store.commitInlineRename()
                },
                onRenameCancel: { [weak self] in
                    self?.store.cancelInlineRename()
                },
                onRenameTextChange: { [weak self] text in
                    self?.store.inlineRenameText = text
                }
            )
            cell.renameField.delegate = self

            loadThumbnail(into: cell, item: item, row: row)
            return cell
        }

        private func loadThumbnail(into cell: ImageRowCell, item: ImageItem, row: Int) {
            let url = item.url
            let itemID = item.id
            let previousURL = cell.displayedURL
            let token = cell.beginThumbnailLoad(for: url)

            if let cached = ThumbnailCache.shared.cached(for: url, maxPixelSize: thumbSize) {
                cell.setThumbnail(cached, fitMode: store.thumbnailFitMode, for: url, token: token)
                return
            }

            // Keep existing pixels if this cell already shows this URL (avoids flash on reload).
            if previousURL != url {
                cell.setThumbnail(nil, fitMode: store.thumbnailFitMode, for: url, token: token)
            }

            let size = thumbSize
            Task.detached(priority: .userInitiated) {
                let image = ThumbnailCache.shared.image(for: url, maxPixelSize: size)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    guard let current = self.store.itemMap[itemID], current.url == url else { return }
                    guard let table = self.tableView else { return }

                    let apply: (ImageRowCell) -> Void = { rowView in
                        rowView.setThumbnail(image, fitMode: self.store.thumbnailFitMode, for: url, token: token)
                    }

                    // Prefer the cell that still represents this item (reuse-safe).
                    if let rowView = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? ImageRowCell,
                       rowView.itemID == itemID {
                        apply(rowView)
                        return
                    }
                    // Row index may have shifted — scan visible rows.
                    let visible = table.rows(in: table.visibleRect)
                    for r in visible.location..<(visible.location + visible.length) {
                        if let rowView = table.view(atColumn: 0, row: r, makeIfNecessary: false) as? ImageRowCell,
                           rowView.itemID == itemID {
                            apply(rowView)
                            break
                        }
                    }
                }
            }
        }

        func reloadVisibleRows() {
            guard let table = tableView else { return }
            let visible = table.rows(in: table.visibleRect)
            guard visible.length > 0 else { return }
            table.reloadData(
                forRowIndexes: IndexSet(integersIn: visible.location..<(visible.location + visible.length)),
                columnIndexes: IndexSet(integer: 0)
            )
        }

        /// Update existing visible cells without destroying them or rebuilding the window key view loop.
        func updateVisibleRowsInPlace() {
            guard let table = tableView else { return }
            let visible = table.rows(in: table.visibleRect)
            guard visible.length > 0 else { return }
            let items = store.displayedItems
            for row in visible.location..<(visible.location + visible.length) {
                guard items.indices.contains(row),
                      let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? ImageRowCell else {
                    continue
                }
                let item = items[row]
                let isRenaming = store.inlineRenameID == item.id
                cell.configure(
                    index: row + 1,
                    itemID: item.id,
                    url: item.url,
                    title: item.displayName,
                    subtitle: plannedSubtitle(for: item),
                    fitMode: store.thumbnailFitMode,
                    isRenaming: isRenaming,
                    renameText: isRenaming ? store.inlineRenameText : item.baseName,
                    onTop: { [weak self] in self?.reorderSingle(item.id) { $0.moveSelectionToTop() } },
                    onUp: { [weak self] in self?.reorderSingle(item.id) { $0.moveSelectionUp() } },
                    onDown: { [weak self] in self?.reorderSingle(item.id) { $0.moveSelectionDown() } },
                    onBottom: { [weak self] in self?.reorderSingle(item.id) { $0.moveSelectionToBottom() } },
                    onRenameCommit: { [weak self] text in
                        guard let self else { return }
                        self.store.inlineRenameText = text
                        _ = self.store.commitInlineRename()
                    },
                    onRenameCancel: { [weak self] in
                        self?.store.cancelInlineRename()
                    },
                    onRenameTextChange: { [weak self] text in
                        self?.store.inlineRenameText = text
                    }
                )
            }
        }

        func reloadVisibleThumbnails() {
            guard let table = tableView else { return }
            let visible = table.rows(in: table.visibleRect)
            guard visible.length > 0 else { return }
            for row in visible.location..<(visible.location + visible.length) {
                guard store.displayedItems.indices.contains(row),
                      let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? ImageRowCell else {
                    continue
                }
                loadThumbnail(into: cell, item: store.displayedItems[row], row: row)
            }
        }

        func focusRenameFieldIfNeeded() {
            guard let renameID = store.inlineRenameID,
                  let table = tableView,
                  let row = store.displayedItems.firstIndex(where: { $0.id == renameID }) else { return }
            table.scrollRowToVisible(row)
            DispatchQueue.main.async { [weak self] in
                guard let self, let table = self.tableView else { return }
                if let cell = table.view(atColumn: 0, row: row, makeIfNecessary: true) as? ImageRowCell {
                    cell.beginEditingName()
                }
            }
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isApplyingSelection, let table = tableView else { return }
            if store.inlineRenameID != nil {
                // Don't steal focus / selection while renaming.
                return
            }
            let ids = Set(table.selectedRowIndexes.compactMap { index -> UUID? in
                store.displayedItems.indices.contains(index) ? store.displayedItems[index].id : nil
            })
            lastSelectedIDs = ids
            store.selectedIDs = ids
            if let focused = store.focusedID, ids.contains(focused) {
                // keep focused
            } else {
                store.focusedID = ids.first ?? (table.selectedRow >= 0 && store.displayedItems.indices.contains(table.selectedRow)
                    ? store.displayedItems[table.selectedRow].id
                    : nil)
            }
            // Prefer the last clicked row as focused for preview.
            let clicked = table.clickedRow
            if clicked >= 0, store.displayedItems.indices.contains(clicked), ids.contains(store.displayedItems[clicked].id) {
                store.focusedID = store.displayedItems[clicked].id
            }
        }

        func applySelection(_ ids: Set<UUID>, in table: NSTableView) {
            isApplyingSelection = true
            defer { isApplyingSelection = false }
            var indexes = IndexSet()
            for (idx, item) in store.displayedItems.enumerated() where ids.contains(item.id) {
                indexes.insert(idx)
            }
            table.selectRowIndexes(indexes, byExtendingSelection: false)
            lastSelectedIDs = ids
        }

        private func plannedSubtitle(for item: ImageItem) -> String? {
            guard store.appMode == .sort else { return nil }
            guard let name = plannedNames[item.id] ?? store.plannedNames[item.id],
                  name != item.displayName else { return nil }
            return "→ \(name)"
        }

        private func reorderSingle(_ id: UUID, _ action: (ImageSortStore) -> Void) {
            store.selectSingle(id)
            action(store)
        }

        // MARK: Drag reorder

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            guard store.displayedItems.indices.contains(row) else { return nil }
            if !store.selectedIDs.contains(store.displayedItems[row].id) {
                store.selectSingle(store.displayedItems[row].id)
                applySelection(store.selectedIDs, in: tableView)
            }
            let ids = store.selectedIDs.map(\.uuidString).joined(separator: ",")
            let item = NSPasteboardItem()
            item.setString(ids, forType: .string)
            return item
        }

        func tableView(
            _ tableView: NSTableView,
            validateDrop info: any NSDraggingInfo,
            proposedRow row: Int,
            proposedDropOperation dropOperation: NSTableView.DropOperation
        ) -> NSDragOperation {
            if dropOperation == .above {
                return .move
            }
            tableView.setDropRow(row, dropOperation: .above)
            return .move
        }

        func tableView(
            _ tableView: NSTableView,
            acceptDrop info: any NSDraggingInfo,
            row: Int,
            dropOperation: NSTableView.DropOperation
        ) -> Bool {
            guard let payload = info.draggingPasteboard.string(forType: .string) else { return false }
            let dragged = payload.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
            guard !dragged.isEmpty else { return false }
            store.moveIDs(dragged, toInsertionIndex: row)
            return true
        }

        // MARK: Menu

        @objc func renameSelection(_ sender: Any?) {
            store.beginInlineRename()
        }

        @objc func cropSelection(_ sender: Any?) {
            if let table = tableView, table.clickedRow >= 0,
               store.displayedItems.indices.contains(table.clickedRow) {
                let id = store.displayedItems[table.clickedRow].id
                NotificationCenter.default.post(name: .picSortStartCrop, object: id)
                return
            }
            if let id = store.focusedItem?.id {
                NotificationCenter.default.post(name: .picSortStartCrop, object: id)
            }
        }

        @objc func moveTop(_ sender: Any?) {
            store.moveSelectionToTop()
        }

        @objc func moveUp(_ sender: Any?) {
            store.moveSelectionUp()
        }

        @objc func moveDown(_ sender: Any?) {
            store.moveSelectionDown()
        }

        @objc func moveBottom(_ sender: Any?) {
            store.moveSelectionToBottom()
        }

        @objc func createGroupWithSelection(_ sender: Any?) {
            store.createGroupWithSelection()
        }

        @objc func deleteSelection(_ sender: Any?) {
            store.deleteSelection()
        }

        // MARK: NSTextFieldDelegate (inline rename)

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            store.inlineRenameText = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                store.cancelInlineRename()
                tableView?.window?.makeFirstResponder(tableView)
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                _ = store.commitInlineRename()
                tableView?.window?.makeFirstResponder(tableView)
                return true
            }
            return false
        }
    }
}

private final class ImageRowCell: NSTableCellView {
    private let indexLabel = NSTextField(labelWithString: "")
    /// Plain layer-backed view — avoids NSImageView wiping `layer.contents` on redraw.
    private let thumbView = ThumbnailLayerView()
    private let titleLabel = NSTextField(labelWithString: "")
    let renameField = NSTextField(string: "")
    private let extensionLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let buttonStack = NSStackView()
    private let nameStack = NSStackView()
    private var onTop: (() -> Void)?
    private var onUp: (() -> Void)?
    private var onDown: (() -> Void)?
    private var onBottom: (() -> Void)?
    private var onRenameCommit: ((String) -> Void)?
    private var onRenameCancel: (() -> Void)?
    private var onRenameTextChange: ((String) -> Void)?

    private(set) var itemID: UUID?
    private(set) var displayedURL: URL?
    private var itemURL: URL?
    private var thumbnailLoadToken = UUID()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        indexLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        indexLabel.textColor = .secondaryLabelColor
        indexLabel.alignment = .right
        indexLabel.translatesAutoresizingMaskIntoConstraints = false

        thumbView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        renameField.isBordered = true
        renameField.isBezeled = true
        renameField.bezelStyle = .roundedBezel
        renameField.isEditable = true
        renameField.isSelectable = true
        renameField.font = .systemFont(ofSize: 13)
        renameField.focusRingType = .default
        renameField.translatesAutoresizingMaskIntoConstraints = false
        renameField.isHidden = true

        extensionLabel.font = .systemFont(ofSize: 13)
        extensionLabel.textColor = .secondaryLabelColor
        extensionLabel.translatesAutoresizingMaskIntoConstraints = false
        extensionLabel.isHidden = true

        subtitleLabel.font = .systemFont(ofSize: 11)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        buttonStack.orientation = .horizontal
        buttonStack.spacing = 4
        buttonStack.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
        buttonStack.isHidden = false
        buttonStack.translatesAutoresizingMaskIntoConstraints = false
        for (sel, symbol, tip) in [
            (#selector(tapTop), "arrow.up.to.line", "置顶"),
            (#selector(tapUp), "arrow.up", "上移"),
            (#selector(tapDown), "arrow.down", "下移"),
            (#selector(tapBottom), "arrow.down.to.line", "置底")
        ] as [(Selector, String, String)] {
            let button = NSButton()
            button.bezelStyle = .inline
            button.isBordered = false
            button.image = NSImage(
                systemSymbolName: symbol,
                accessibilityDescription: tip
            )
            button.toolTip = tip
            button.target = self
            button.action = sel
            button.setButtonType(.momentaryPushIn)
            button.imagePosition = .imageOnly
            button.contentTintColor = .secondaryLabelColor
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 28),
                button.heightAnchor.constraint(equalToConstant: 28)
            ])
            buttonStack.addArrangedSubview(button)
        }

        let renameRow = NSStackView(views: [renameField, extensionLabel])
        renameRow.orientation = .horizontal
        renameRow.spacing = 4
        renameRow.alignment = .centerY

        nameStack.orientation = .vertical
        nameStack.alignment = .leading
        nameStack.spacing = 1
        nameStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameStack.translatesAutoresizingMaskIntoConstraints = false
        nameStack.addArrangedSubview(titleLabel)
        nameStack.addArrangedSubview(renameRow)
        nameStack.addArrangedSubview(subtitleLabel)

        addSubview(indexLabel)
        addSubview(thumbView)
        addSubview(nameStack)
        addSubview(buttonStack)

        NSLayoutConstraint.activate([
            indexLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            indexLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            indexLabel.widthAnchor.constraint(equalToConstant: 32),

            thumbView.leadingAnchor.constraint(equalTo: indexLabel.trailingAnchor, constant: 10),
            thumbView.centerYAnchor.constraint(equalTo: centerYAnchor),
            thumbView.widthAnchor.constraint(equalToConstant: 40),
            thumbView.heightAnchor.constraint(equalToConstant: 40),

            nameStack.leadingAnchor.constraint(equalTo: thumbView.trailingAnchor, constant: 12),
            nameStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            nameStack.trailingAnchor.constraint(lessThanOrEqualTo: buttonStack.leadingAnchor, constant: -12),

            renameField.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
            renameField.widthAnchor.constraint(lessThanOrEqualToConstant: 280),

            buttonStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            buttonStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            buttonStack.widthAnchor.constraint(greaterThanOrEqualToConstant: 128)
        ])
    }

    func configure(
        index: Int,
        itemID: UUID,
        url: URL,
        title: String,
        subtitle: String?,
        fitMode: ThumbnailFitMode,
        isRenaming: Bool,
        renameText: String,
        onTop: @escaping () -> Void,
        onUp: @escaping () -> Void,
        onDown: @escaping () -> Void,
        onBottom: @escaping () -> Void,
        onRenameCommit: @escaping (String) -> Void,
        onRenameCancel: @escaping () -> Void,
        onRenameTextChange: @escaping (String) -> Void
    ) {
        indexLabel.stringValue = "\(index)"
        self.itemID = itemID
        itemURL = url
        titleLabel.stringValue = title
        subtitleLabel.stringValue = subtitle ?? ""
        subtitleLabel.isHidden = subtitle == nil || isRenaming
        applyFitMode(fitMode)

        titleLabel.isHidden = isRenaming
        renameField.isHidden = !isRenaming
        let ext = url.pathExtension
        extensionLabel.stringValue = ext.isEmpty ? "" : ".\(ext)"
        extensionLabel.isHidden = !isRenaming || ext.isEmpty
        if isRenaming {
            renameField.stringValue = renameText
        }

        self.onTop = onTop
        self.onUp = onUp
        self.onDown = onDown
        self.onBottom = onBottom
        self.onRenameCommit = onRenameCommit
        self.onRenameCancel = onRenameCancel
        self.onRenameTextChange = onRenameTextChange
    }

    func beginEditingName() {
        guard !renameField.isHidden else { return }
        window?.makeFirstResponder(renameField)
        renameField.currentEditor()?.selectAll(nil)
    }

    @discardableResult
    func beginThumbnailLoad(for url: URL) -> UUID {
        let token = UUID()
        thumbnailLoadToken = token
        displayedURL = url
        return token
    }

    func setThumbnail(_ image: CGImage?, fitMode: ThumbnailFitMode, for url: URL, token: UUID) {
        guard token == thumbnailLoadToken else { return }
        applyFitMode(fitMode)
        displayedURL = url
        thumbView.setImage(image)
    }

    private func applyFitMode(_ fitMode: ThumbnailFitMode) {
        thumbView.setFitMode(fitMode)
    }

    @objc private func tapTop() { onTop?() }
    @objc private func tapUp() { onUp?() }
    @objc private func tapDown() { onDown?() }
    @objc private func tapBottom() { onBottom?() }
}

/// Displays a `CGImage` via `layer.contents` without NSImageView redraw side effects.
private final class ThumbnailLayerView: NSView {
    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        layer?.contentsGravity = .resizeAspectFill
        layer?.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setFitMode(_ fitMode: ThumbnailFitMode) {
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.contentsGravity = fitMode == .crop ? .resizeAspectFill : .resizeAspect
    }

    func setImage(_ image: CGImage?) {
        wantsLayer = true
        layer?.contents = image
        layer?.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        needsDisplay = true
    }
}
