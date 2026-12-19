import SwiftUI
import UniformTypeIdentifiers
import AppKit

/// Single gap between tiles. Prefer `placeBefore` on the right-hand neighbor so
/// left-cell "after" and right-cell "before" share one midpoint indicator.
private struct DropInsertion: Equatable {
    var targetID: UUID
    var placeBefore: Bool
}

private let gridGutter: CGFloat = 14
private let cellPadding: CGFloat = 6
/// Distance from image edge to the midpoint between two neighboring images.
private let insertMidOffset: CGFloat = cellPadding + gridGutter / 2
private let insertLineWidth: CGFloat = 5

struct ThumbnailSortView: View {
    @Environment(ImageSortStore.self) private var store
    @State private var draggingIDs: Set<UUID> = []
    @State private var insertion: DropInsertion?
    /// Snapshot of pool order while dragging — avoids rebuilding displayedItems on every mouse move.
    @State private var dragOrderedIDs: [UUID] = []

    private var columnCount: Int {
        max(2, min(store.thumbnailColumnsPerRow, 12))
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 72), spacing: gridGutter), count: columnCount)
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: gridGutter) {
                ForEach(Array(store.displayedItems.enumerated()), id: \.element.id) { index, item in
                    ThumbnailDropCell(
                        index: index,
                        item: item,
                        aspect: store.thumbnailAspect.ratio,
                        fitMode: store.thumbnailFitMode,
                        isSelected: store.selectedIDs.contains(item.id),
                        showInsertion: insertion?.targetID == item.id,
                        placeBefore: insertion?.placeBefore ?? true,
                        columnCount: columnCount,
                        orderedIDs: dragOrderedIDs,
                        store: store,
                        draggingIDs: $draggingIDs,
                        insertion: $insertion,
                        dragOrderedIDs: $dragOrderedIDs,
                        onClick: { mods in
                            store.handleClick(item.id, modifiers: mods)
                        },
                        onBeginDrag: {
                            beginDrag(from: item.id)
                        }
                    )
                }
            }
            .padding(16)
            // Avoid implicit ForEach move animations — they feel laggy on drop.
            .transaction { $0.animation = nil }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .contextMenu {
            Button("裁切") {
                let id = store.focusedItem?.id ?? store.selectedIDs.first
                NotificationCenter.default.post(name: .picSortStartCrop, object: id)
            }
            .disabled(store.focusedItem == nil && store.selectedIDs.isEmpty)
            Divider()
            Button("置顶") { store.moveSelectionToTop() }
                .disabled(store.selectedIDs.isEmpty)
            Button("上移") { store.moveSelectionUp() }
                .disabled(store.selectedIDs.isEmpty)
            Button("下移") { store.moveSelectionDown() }
                .disabled(store.selectedIDs.isEmpty)
            Button("置底") { store.moveSelectionToBottom() }
                .disabled(store.selectedIDs.isEmpty)
            Divider()
            Button("用选中项新建分组") { store.createGroupWithSelection() }
                .disabled(store.selectedIDs.isEmpty)
            Divider()
            Button("移到废纸篓", role: .destructive) {
                store.deleteSelection()
            }
            .disabled(!store.canDeleteSelection)
        }
    }

    private func beginDrag(from id: UUID) -> NSItemProvider {
        if !store.selectedIDs.contains(id) {
            store.selectSingle(id)
        }
        draggingIDs = store.selectedIDs
        dragOrderedIDs = store.displayedItems.map(\.id)
        let payload = store.selectedIDs.map(\.uuidString).joined(separator: ",")
        return NSItemProvider(object: payload as NSString)
    }
}

/// Owns per-cell width state so drop hit-testing stays accurate without a shared PreferenceKey.
private struct ThumbnailDropCell: View {
    let index: Int
    let item: ImageItem
    let aspect: CGFloat
    let fitMode: ThumbnailFitMode
    let isSelected: Bool
    let showInsertion: Bool
    let placeBefore: Bool
    let columnCount: Int
    let orderedIDs: [UUID]
    let store: ImageSortStore
    @Binding var draggingIDs: Set<UUID>
    @Binding var insertion: DropInsertion?
    @Binding var dragOrderedIDs: [UUID]
    let onClick: (NSEvent.ModifierFlags) -> Void
    let onBeginDrag: () -> NSItemProvider

    @State private var cellWidth: CGFloat = 180
    @State private var isHovered = false

    private var isRenaming: Bool {
        store.inlineRenameID == item.id
    }

    var body: some View {
        ThumbnailCell(
            index: index,
            item: item,
            aspect: aspect,
            fitMode: fitMode,
            isSelected: isSelected,
            isHovered: isHovered,
            showInsertion: showInsertion,
            placeBefore: placeBefore,
            isRenaming: isRenaming,
            renameText: Binding(
                get: { store.inlineRenameText },
                set: { store.inlineRenameText = $0 }
            ),
            onRenameCommit: { store.commitInlineRename() },
            onRenameCancel: { store.cancelInlineRename() }
        )
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { cellWidth = geo.size.width }
                    .onChange(of: geo.size.width) { _, width in
                        if abs(cellWidth - width) > 0.5 {
                            cellWidth = width
                        }
                    }
            }
        )
        .pointingHandCursor($isHovered)
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .onTapGesture {
            guard !isRenaming else { return }
            let mods = NSApp.currentEvent?.modifierFlags ?? []
            onClick(mods)
        }
        .onDrag(onBeginDrag)
        .onDrop(of: [.text], delegate: ThumbnailDropDelegate(
            targetID: item.id,
            cellWidth: cellWidth,
            columnCount: columnCount,
            orderedIDs: orderedIDs.isEmpty ? [] : orderedIDs,
            store: store,
            draggingIDs: $draggingIDs,
            insertion: $insertion,
            dragOrderedIDs: $dragOrderedIDs
        ))
    }
}

private struct ThumbnailCell: View {
    let index: Int
    let item: ImageItem
    let aspect: CGFloat
    let fitMode: ThumbnailFitMode
    let isSelected: Bool
    let isHovered: Bool
    let showInsertion: Bool
    let placeBefore: Bool
    let isRenaming: Bool
    @Binding var renameText: String
    let onRenameCommit: () -> Void
    let onRenameCancel: () -> Void

    @FocusState private var renameFocused: Bool

    private var borderColor: Color {
        if isSelected || isRenaming { return Color.accentColor }
        if isHovered { return Color.accentColor.opacity(0.55) }
        return Color(nsColor: .separatorColor)
    }

    private var fillColor: Color {
        if isSelected || isRenaming { return Color.accentColor.opacity(0.12) }
        if isHovered { return Color.primary.opacity(0.06) }
        return .clear
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .topLeading) {
                CachedThumbnail(
                    url: item.url,
                    revision: item.contentRevision,
                    maxPixelSize: 320,
                    fitMode: fitMode,
                    imageBorderColor: borderColor,
                    imageBorderWidth: isSelected || isHovered || isRenaming ? 2 : 1
                )
                .aspectRatio(aspect, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipped()
                .opacity(isHovered && !isSelected && !isRenaming ? 0.92 : 1)

                Text("\(index + 1)")
                    .font(.system(.caption2, design: .monospaced).weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(6)
            }
            .overlay(alignment: placeBefore ? .leading : .trailing) {
                if showInsertion {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: insertLineWidth)
                        .padding(.vertical, 4)
                        .shadow(color: Color.accentColor.opacity(0.5), radius: 5)
                        .offset(x: (placeBefore ? -1 : 1) * insertMidOffset)
                }
            }

            if isRenaming {
                HStack(spacing: 2) {
                    TextField("文件名", text: $renameText)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                        .focused($renameFocused)
                        .onSubmit { onRenameCommit() }
                        .onExitCommand { onRenameCancel() }
                    if !item.fileExtension.isEmpty {
                        Text(".\(item.fileExtension)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .onAppear { renameFocused = true }
            } else {
                Text(item.displayName)
                    .font(.caption)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(cellPadding)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(fillColor)
        )
        .contentShape(Rectangle())
    }
}

private struct ThumbnailDropDelegate: DropDelegate {
    let targetID: UUID
    let cellWidth: CGFloat
    let columnCount: Int
    let orderedIDs: [UUID]
    let store: ImageSortStore
    @Binding var draggingIDs: Set<UUID>
    @Binding var insertion: DropInsertion?
    @Binding var dragOrderedIDs: [UUID]

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.text])
    }

    func dropEntered(info: DropInfo) {
        updateInsertion(info: info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal {
        updateInsertion(info: info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if insertion?.targetID == targetID {
            insertion = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        let dropTarget = insertion?.targetID ?? targetID
        let placeBefore = insertion?.placeBefore ?? true
        // Prefer in-memory drag IDs — avoids async NSItemProvider hop that makes release feel laggy.
        var ids = Array(draggingIDs)
        if ids.isEmpty, let payload = Self.pasteboardPayload() {
            ids = payload
        }

        insertion = nil
        draggingIDs = []
        dragOrderedIDs = []

        guard !ids.isEmpty else { return false }

        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
            store.reorderByDragging(draggedIDs: ids, to: dropTarget, placeBefore: placeBefore)
        }
        return true
    }

    private static func pasteboardPayload() -> [UUID]? {
        guard let string = NSPasteboard(name: .drag).string(forType: .string),
              !string.hasPrefix("group:") else { return nil }
        let ids = string.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
        return ids.isEmpty ? nil : ids
    }

    private func updateInsertion(info: DropInfo) {
        if draggingIDs.contains(targetID) {
            if insertion != nil { insertion = nil }
            return
        }
        let preferBefore = info.location.x < max(cellWidth, 1) / 2
        let next = canonicalize(hoveringBefore: preferBefore)
        if insertion != next {
            insertion = next
        }
    }

    /// Map left-tile "after" → right-tile "before" when both sit on the same row,
    /// so only one midpoint indicator appears between them.
    private func canonicalize(hoveringBefore: Bool) -> DropInsertion {
        let ids = orderedIDs.isEmpty ? store.displayedItems.map(\.id) : orderedIDs
        if hoveringBefore {
            return DropInsertion(targetID: targetID, placeBefore: true)
        }
        guard let idx = ids.firstIndex(of: targetID),
              idx + 1 < ids.count else {
            return DropInsertion(targetID: targetID, placeBefore: false)
        }
        let nextID = ids[idx + 1]
        let sameRow = (idx / columnCount) == ((idx + 1) / columnCount)
        if sameRow {
            return DropInsertion(targetID: nextID, placeBefore: true)
        }
        return DropInsertion(targetID: targetID, placeBefore: false)
    }
}
