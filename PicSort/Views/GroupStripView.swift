import SwiftUI
import UniformTypeIdentifiers
import AppKit

private struct GroupInsertion: Equatable {
    var groupID: UUID
    var placeBefore: Bool
    /// true = dropping images into the group; false = reordering groups
    var isContentDrop: Bool
}

struct GroupStripView: View {
    @EnvironmentObject private var store: ImageSortStore
    @State private var editingGroupID: UUID?
    @State private var editingName: String = ""
    @State private var dropTargetGroupID: UUID?
    @State private var dropOnUngrouped = false
    /// When reordering groups: insert before/after this group.
    @State private var groupInsertion: GroupInsertion?

    private let tileSize: CGFloat = 104

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("暂存组")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)

                if store.projectFileExists {
                    Text("已有保存")
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary.opacity(0.5), in: Capsule())
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Button {
                    store.refreshFolder()
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(store.folderURL == nil)
                .help("从磁盘重新读取图片，并按文件名回填当前分组")

                Button {
                    store.saveProject()
                } label: {
                    Label("保存分组", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderless)
                .disabled(!store.canSaveOrLoadProject)
                .help("保存到当前文件夹 \(GroupPersistence.fileName)")

                Button {
                    store.loadProject()
                } label: {
                    Label("载入分组", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderless)
                .disabled(store.folderURL == nil || !store.projectFileExists)
                .help("从当前文件夹载入已保存的分组")

                Divider()
                    .frame(height: 16)

                Button {
                    beginRename(store.createGroup())
                } label: {
                    Label("新建组", systemImage: "plus.circle")
                }
                .buttonStyle(.borderless)

                Menu {
                    ForEach(store.groups) { group in
                        Button("加入「\(group.name)」") {
                            store.addSelectionToGroup(group.id)
                        }
                    }
                } label: {
                    Label("选中项加入…", systemImage: "rectangle.stack.badge.plus")
                }
                .disabled(store.selectedIDs.isEmpty || store.groups.isEmpty)

                Button {
                    store.removeSelectionFromGroup()
                } label: {
                    Label("移出组", systemImage: "rectangle.badge.minus")
                }
                .buttonStyle(.borderless)
                .disabled(store.selectedIDs.isEmpty || store.activeGroupID == nil)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    GroupTile(
                        title: "未分组",
                        count: store.ungroupedIDs.count,
                        coverURL: coverURL(for: store.ungroupedIDs),
                        selected: store.activeGroupID == nil,
                        highlighted: dropOnUngrouped,
                        insertion: nil,
                        size: tileSize,
                        placeholderSymbol: "tray",
                        isEditing: false,
                        editingText: .constant(""),
                        onTap: { store.selectPool(groupID: nil) },
                        onSubmitRename: {},
                        onCancelRename: {}
                    )
                    .onDrop(of: [.text], isTargeted: $dropOnUngrouped) { providers in
                        handleDropToUngrouped(providers)
                    }

                    ForEach(store.groups) { group in
                        groupTile(group)
                    }
                }
                .padding(.vertical, 2)
                .padding(.trailing, 4)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func coverURL(for ids: [UUID]) -> URL? {
        guard let first = ids.first else { return nil }
        return store.itemMap[first]?.url
    }

    private func beginRename(_ group: StagingGroup) {
        editingName = group.name
        editingGroupID = group.id
    }

    private func commitRename(for groupID: UUID) {
        store.renameGroup(groupID, to: editingName)
        if editingGroupID == groupID {
            editingGroupID = nil
        }
    }

    private func groupTile(_ group: StagingGroup) -> some View {
        let isEditing = editingGroupID == group.id
        let insertion = groupInsertion?.groupID == group.id ? groupInsertion : nil
        let highlighted = (insertion?.isContentDrop == true) || dropTargetGroupID == group.id

        return GroupTile(
            title: group.name,
            count: group.itemIDs.count,
            coverURL: coverURL(for: group.itemIDs),
            selected: store.activeGroupID == group.id,
            highlighted: highlighted,
            insertion: insertion.flatMap { $0.isContentDrop ? nil : $0 },
            size: tileSize,
            placeholderSymbol: "square.stack.3d.up",
            isEditing: isEditing,
            editingText: $editingName,
            onTap: { store.selectPool(groupID: group.id) },
            onSubmitRename: { commitRename(for: group.id) },
            onCancelRename: {
                editingName = group.name
                editingGroupID = nil
            }
        )
        .onDrop(of: [.text], delegate: GroupTileDropDelegate(
            groupID: group.id,
            tileWidth: tileSize,
            store: store,
            insertion: $groupInsertion
        ))
        .contextMenu {
            Button("打开此组") { store.selectPool(groupID: group.id) }
            Button("将选中项加入此组") {
                store.addSelectionToGroup(group.id)
            }
            .disabled(store.selectedIDs.isEmpty)
            Button("重命名…") {
                beginRename(group)
            }
            Divider()
            Button("删除组", role: .destructive) {
                if editingGroupID == group.id {
                    editingGroupID = nil
                }
                store.deleteGroup(group.id)
            }
        }
        .onDrag {
            NSItemProvider(object: "group:\(group.id.uuidString)" as NSString)
        }
    }

    private func handleDropToUngrouped(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let string = object as? String, !string.hasPrefix("group:") else { return }
            let ids = string.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
            Task { @MainActor in
                store.removeIDsFromGroups(ids)
            }
        }
        return true
    }
}

private struct GroupTileDropDelegate: DropDelegate {
    let groupID: UUID
    let tileWidth: CGFloat
    let store: ImageSortStore
    @Binding var insertion: GroupInsertion?

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.text])
    }

    func dropEntered(info: DropInfo) {
        update(info: info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal {
        update(info: info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if insertion?.groupID == groupID {
            insertion = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        let current = insertion
        defer { insertion = nil }

        let providers = info.itemProviders(for: [.text])
        guard let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let string = object as? String else { return }
            Task { @MainActor in
                if string.hasPrefix("group:") {
                    let raw = String(string.dropFirst(6))
                    guard let dragged = UUID(uuidString: raw) else { return }
                    let placeBefore = current?.groupID == groupID ? (current?.placeBefore ?? true) : true
                    if placeBefore {
                        store.reorderGroups(draggedID: dragged, before: groupID)
                    } else {
                        // Insert after: reorder before the next group, or append.
                        if let idx = store.groups.firstIndex(where: { $0.id == groupID }),
                           idx + 1 < store.groups.count {
                            store.reorderGroups(draggedID: dragged, before: store.groups[idx + 1].id)
                        } else {
                            store.reorderGroups(draggedID: dragged, before: nil)
                        }
                    }
                    return
                }
                let ids = string.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
                store.addIDs(ids, toGroup: groupID)
            }
        }
        return true
    }

    private func update(info: DropInfo) {
        let dragString = NSPasteboard(name: .drag).string(forType: .string) ?? ""
        let isGroupDrag = dragString.hasPrefix("group:")
        let placeBefore = info.location.x < tileWidth / 2
        let next = GroupInsertion(
            groupID: groupID,
            placeBefore: placeBefore,
            isContentDrop: !isGroupDrag
        )
        if insertion != next {
            insertion = next
        }
    }
}

private struct GroupTile: View {
    let title: String
    let count: Int
    let coverURL: URL?
    let selected: Bool
    let highlighted: Bool
    let insertion: GroupInsertion?
    let size: CGFloat
    let placeholderSymbol: String
    let isEditing: Bool
    @Binding var editingText: String
    let onTap: () -> Void
    let onSubmitRename: () -> Void
    let onCancelRename: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.primary.opacity(isHovered && !selected ? 0.1 : 0.05))

                if let coverURL {
                    CachedThumbnail(url: coverURL, maxPixelSize: 240, fitMode: .crop)
                        .frame(width: size, height: size)
                        .clipped()
                } else {
                    Image(systemName: placeholderSymbol)
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(.tertiary)
                }

                VStack {
                    HStack {
                        Spacer(minLength: 0)
                        Text("\(count)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    Spacer(minLength: 0)
                }
                .padding(8)
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(borderColor, lineWidth: selected || highlighted || isEditing || isHovered ? 2.5 : 1)
            }
            // Sit in the middle of the 12pt gap between group tiles.
            .overlay(alignment: insertion?.placeBefore == false ? .trailing : .leading) {
                if let insertion {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: 3)
                        .padding(.vertical, 8)
                        .shadow(color: Color.accentColor.opacity(0.55), radius: 4)
                        .offset(x: insertion.placeBefore ? -6 : 6)
                }
            }
            .shadow(color: .black.opacity(selected || isHovered ? 0.12 : 0.04), radius: selected || isHovered ? 8 : 3, y: 2)

            if isEditing {
                InlineRenameField(
                    text: $editingText,
                    onSubmit: onSubmitRename,
                    onCancel: onCancelRename
                )
                .frame(width: size, height: 24)
            } else {
                Text(title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .frame(width: size)
            }
        }
        .contentShape(Rectangle())
        .pointingHandCursor($isHovered)
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .onTapGesture {
            if !isEditing {
                onTap()
            }
        }
    }

    private var borderColor: Color {
        if highlighted { return .orange }
        if selected || isEditing { return .accentColor }
        if isHovered { return Color.accentColor.opacity(0.55) }
        return Color.primary.opacity(0.12)
    }
}

/// NSTextField wrapper that focuses and selects the entire name on appear.
private struct InlineRenameField: NSViewRepresentable {
    @Binding var text: String
    var onSubmit: () -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, onSubmit: onSubmit, onCancel: onCancel)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.placeholderString = "组名"
        field.isBordered = true
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.focusRingType = .default
        field.delegate = context.coordinator
        field.font = .systemFont(ofSize: 12)
        field.alignment = .center
        context.coordinator.field = field

        DispatchQueue.main.async {
            context.coordinator.focusAndSelectAll()
        }
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.text = $text
        context.coordinator.onSubmit = onSubmit
        context.coordinator.onCancel = onCancel
        if nsView.stringValue != text, nsView.currentEditor() == nil {
            nsView.stringValue = text
        }
        if !context.coordinator.didFocus {
            DispatchQueue.main.async {
                context.coordinator.focusAndSelectAll()
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var onSubmit: () -> Void
        var onCancel: () -> Void
        weak var field: NSTextField?
        var didFocus = false
        private var originalText: String
        private var isCancelling = false

        init(text: Binding<String>, onSubmit: @escaping () -> Void, onCancel: @escaping () -> Void) {
            self.text = text
            self.onSubmit = onSubmit
            self.onCancel = onCancel
            self.originalText = text.wrappedValue
        }

        func focusAndSelectAll() {
            guard let field, !didFocus else { return }
            guard let window = field.window else {
                DispatchQueue.main.async { [weak self] in
                    self?.focusAndSelectAll()
                }
                return
            }
            window.makeFirstResponder(field)
            field.currentEditor()?.selectAll(nil)
            didFocus = true
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            text.wrappedValue = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                onSubmit()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                isCancelling = true
                text.wrappedValue = originalText
                field?.stringValue = originalText
                onCancel()
                return true
            }
            return false
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard didFocus, !isCancelling else { return }
            onSubmit()
        }
    }
}
