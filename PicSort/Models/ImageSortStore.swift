import Foundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class ImageSortStore: ObservableObject {
    @Published var items: [ImageItem] = []
    /// Order of images not assigned to any staging group.
    @Published var ungroupedIDs: [UUID] = []
    @Published var groups: [StagingGroup] = []
    /// `nil` means the ungrouped pool is active.
    @Published var activeGroupID: UUID?
    @Published var selectedIDs: Set<UUID> = []
    @Published var focusedID: UUID?
    @Published var folderURL: URL?
    @Published var recentFolders: [URL] = []
    @Published var viewMode: ViewMode = .list
    @Published var fileSortKey: FileSortKey {
        didSet { UserDefaults.standard.set(fileSortKey.rawValue, forKey: "fileSortKey") }
    }
    @Published var fileSortAscending: Bool {
        didSet { UserDefaults.standard.set(fileSortAscending, forKey: "fileSortAscending") }
    }
    /// Naming for the ungrouped pool.
    @Published var renamePattern: RenamePattern = .padded
    @Published var namePrefix: String = "img_"
    @Published var startIndex: Int = 1
    @Published var padWidth: Int = 3
    @Published var thumbnailAspect: ThumbnailAspect {
        didSet { UserDefaults.standard.set(thumbnailAspect.rawValue, forKey: "thumbnailAspect") }
    }
    @Published var thumbnailFitMode: ThumbnailFitMode {
        didSet { UserDefaults.standard.set(thumbnailFitMode.rawValue, forKey: "thumbnailFitMode") }
    }
    @Published var thumbnailColumnsPerRow: Int {
        didSet { UserDefaults.standard.set(thumbnailColumnsPerRow, forKey: "thumbnailColumnsPerRow") }
    }
    /// Slideshow advance interval in seconds (persisted).
    @Published var slideshowInterval: Double {
        didSet { UserDefaults.standard.set(slideshowInterval, forKey: "slideshowInterval") }
    }
    @Published var appMode: AppMode {
        didSet { UserDefaults.standard.set(appMode.rawValue, forKey: "appMode") }
    }
    @Published var convertFormat: ConvertOutputFormat {
        didSet { UserDefaults.standard.set(convertFormat.rawValue, forKey: "convertFormat") }
    }
    @Published var convertQuality: Double {
        didSet { UserDefaults.standard.set(convertQuality, forKey: "convertQuality") }
    }
    @Published var convertResizeMode: ConvertResizeMode {
        didSet { UserDefaults.standard.set(convertResizeMode.rawValue, forKey: "convertResizeMode") }
    }
    @Published var convertResizePercent: Int {
        didSet { UserDefaults.standard.set(convertResizePercent, forKey: "convertResizePercent") }
    }
    @Published var convertMaxWidth: Int {
        didSet { UserDefaults.standard.set(convertMaxWidth, forKey: "convertMaxWidth") }
    }
    @Published var convertMaxHeight: Int {
        didSet { UserDefaults.standard.set(convertMaxHeight, forKey: "convertMaxHeight") }
    }
    @Published var convertCropTop: Int {
        didSet { UserDefaults.standard.set(convertCropTop, forKey: "convertCropTop") }
    }
    @Published var convertCropRight: Int {
        didSet { UserDefaults.standard.set(convertCropRight, forKey: "convertCropRight") }
    }
    @Published var convertCropBottom: Int {
        didSet { UserDefaults.standard.set(convertCropBottom, forKey: "convertCropBottom") }
    }
    @Published var convertCropLeft: Int {
        didSet { UserDefaults.standard.set(convertCropLeft, forKey: "convertCropLeft") }
    }
    @Published var convertCropPerSide: Bool {
        didSet { UserDefaults.standard.set(convertCropPerSide, forKey: "convertCropPerSide") }
    }
    @Published var convertDestination: ConvertOutputDestination {
        didSet { UserDefaults.standard.set(convertDestination.rawValue, forKey: "convertDestination") }
    }
    @Published var convertCustomFolderURL: URL?
    @Published var isConverting: Bool = false
    @Published var convertProgress: (done: Int, total: Int) = (0, 0)
    @Published var isDirty: Bool = false
    @Published var lastMessage: String?
    @Published var showRenameConfirm: Bool = false
    @Published var showDeleteConfirm: Bool = false
    @Published var showConvertConfirm: Bool = false
    @Published var showConvertResult: Bool = false
    @Published var lastConvertResult: ConvertJobResult?
    @Published var lastJobKind: BatchJobKind = .convert
    @Published var showDeleteConvertedSourcesConfirm: Bool = false
    @Published var showCropConfirm: Bool = false
    @Published var pendingConvertScope: ConvertScope = .selection
    @Published var pendingConvertSourceBytes: Int64 = 0

    enum BatchJobKind {
        case convert
        case edgeCrop

        var doneTitle: String {
            switch self {
            case .convert: return "转换完成"
            case .edgeCrop: return "裁切完成"
            }
        }

        var progressVerb: String {
            switch self {
            case .convert: return "转换"
            case .edgeCrop: return "裁切"
            }
        }
    }
    @Published var pendingPlan: [RenamePlanItem] = []
    @Published private(set) var plannedNames: [UUID: String] = [:]
    @Published private(set) var projectFileExists: Bool = false
    /// Inline single-file rename (basename only, extension kept).
    @Published var inlineRenameID: UUID?
    @Published var inlineRenameText: String = ""

    private var initialOrderIDs: [UUID] = []
    private var anchorID: UUID?
    private let recentFoldersKey = "recentFolders"
    /// Persist / File → Recent menu capacity.
    static let maxRecentFolders = 20
    /// Sidebar / empty-state short list.
    static let sidebarRecentLimit = 5
    private var maxRecentFolders: Int { Self.maxRecentFolders }
    private var convertTask: Task<Void, Never>?

    enum ConvertScope {
        case selection
        case allDisplayed
    }

    static func defaultPrefix(forGroupName name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "组-" : "\(trimmed)-"
    }

    init() {
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: "thumbnailAspect"),
           let aspect = ThumbnailAspect(rawValue: raw) {
            thumbnailAspect = aspect
        } else {
            thumbnailAspect = .square
        }
        if let raw = defaults.string(forKey: "thumbnailFitMode"),
           let mode = ThumbnailFitMode(rawValue: raw) {
            thumbnailFitMode = mode
        } else {
            thumbnailFitMode = .crop
        }
        let columns = defaults.integer(forKey: "thumbnailColumnsPerRow")
        thumbnailColumnsPerRow = (2...12).contains(columns) ? columns : 4
        let interval = defaults.double(forKey: "slideshowInterval")
        slideshowInterval = (0.1...60).contains(interval) ? interval : 3
        if let raw = defaults.string(forKey: "fileSortKey"),
           let key = FileSortKey(rawValue: raw) {
            fileSortKey = key
        } else {
            fileSortKey = .name
        }
        if defaults.object(forKey: "fileSortAscending") != nil {
            fileSortAscending = defaults.bool(forKey: "fileSortAscending")
        } else {
            fileSortAscending = true
        }
        if let raw = defaults.string(forKey: "appMode"),
           let mode = AppMode(rawValue: raw) {
            appMode = mode
        } else {
            appMode = .sort
        }
        if let raw = defaults.string(forKey: "convertFormat"),
           let format = ConvertOutputFormat(rawValue: raw) {
            convertFormat = format
        } else {
            convertFormat = .jpeg
        }
        let quality = defaults.double(forKey: "convertQuality")
        convertQuality = (0.1...1.0).contains(quality) ? quality : 0.9
        if let raw = defaults.string(forKey: "convertResizeMode"),
           let mode = ConvertResizeMode(rawValue: raw) {
            convertResizeMode = mode
        } else {
            convertResizeMode = .none
        }
        let percent = defaults.integer(forKey: "convertResizePercent")
        convertResizePercent = (1...100).contains(percent) ? percent : 100
        convertMaxWidth = max(0, defaults.integer(forKey: "convertMaxWidth"))
        convertMaxHeight = max(0, defaults.integer(forKey: "convertMaxHeight"))
        convertCropTop = max(0, defaults.integer(forKey: "convertCropTop"))
        convertCropRight = max(0, defaults.integer(forKey: "convertCropRight"))
        convertCropBottom = max(0, defaults.integer(forKey: "convertCropBottom"))
        convertCropLeft = max(0, defaults.integer(forKey: "convertCropLeft"))
        if defaults.object(forKey: "convertCropPerSide") != nil {
            convertCropPerSide = defaults.bool(forKey: "convertCropPerSide")
        } else {
            convertCropPerSide = false
        }
        if let raw = defaults.string(forKey: "convertDestination"),
           let dest = ConvertOutputDestination(rawValue: raw) {
            convertDestination = dest
        } else {
            convertDestination = .currentFolder
        }
        if let path = defaults.string(forKey: "convertCustomFolderPath"), !path.isEmpty {
            convertCustomFolderURL = URL(fileURLWithPath: path)
        }
        recentFolders = Self.loadRecentFolders(from: defaults)
    }

    // MARK: - Derived

    var itemMap: [UUID: ImageItem] {
        Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
    }

    var activeGroup: StagingGroup? {
        guard let activeGroupID else { return nil }
        return groups.first { $0.id == activeGroupID }
    }

    var activeGroupIndex: Int? {
        guard let activeGroupID else { return nil }
        return groups.firstIndex { $0.id == activeGroupID }
    }

    /// Items currently shown / sortable (active group or ungrouped).
    var displayedItems: [ImageItem] {
        let map = itemMap
        if let group = activeGroup {
            return group.itemIDs.compactMap { map[$0] }
        }
        return ungroupedIDs.compactMap { map[$0] }
    }

    var canExecute: Bool {
        !items.isEmpty && isDirty
    }

    var selectedItems: [ImageItem] {
        let map = itemMap
        return selectedIDs.compactMap { map[$0] }
    }

    var focusedItem: ImageItem? {
        if let focusedID, let item = itemMap[focusedID] {
            return item
        }
        return selectedItems.first
    }

    var previewPlan: [RenamePlanItem] {
        buildFullPlan()
    }

    private func buildFullPlan() -> [RenamePlanItem] {
        let map = itemMap
        var plan: [RenamePlanItem] = []
        for group in groups {
            let groupItems = group.itemIDs.compactMap { map[$0] }
            plan += RenameService.buildPlan(
                items: groupItems,
                pattern: group.renamePattern,
                prefix: group.namePrefix,
                startIndex: group.startIndex,
                padWidth: group.padWidth
            )
        }
        let ungrouped = ungroupedIDs.compactMap { map[$0] }
        plan += RenameService.buildPlan(
            items: ungrouped,
            pattern: renamePattern,
            prefix: namePrefix,
            startIndex: startIndex,
            padWidth: padWidth
        )
        return plan
    }

    func refreshPlannedNames() {
        plannedNames = Dictionary(uniqueKeysWithValues: buildFullPlan().map { ($0.id, $0.toName) })
    }

    // MARK: - Active naming bindings (ungrouped or selected group)

    var activeNamePrefix: String {
        get { activeGroup?.namePrefix ?? namePrefix }
        set {
            if let idx = activeGroupIndex {
                var group = groups[idx]
                group.namePrefix = newValue
                groups[idx] = group
            } else {
                namePrefix = newValue
            }
            refreshPlannedNames()
        }
    }

    var activeRenamePattern: RenamePattern {
        get { activeGroup?.renamePattern ?? renamePattern }
        set {
            if let idx = activeGroupIndex {
                var group = groups[idx]
                group.renamePattern = newValue
                groups[idx] = group
            } else {
                renamePattern = newValue
            }
            refreshPlannedNames()
        }
    }

    var activeStartIndex: Int {
        get { activeGroup?.startIndex ?? startIndex }
        set {
            if let idx = activeGroupIndex {
                var group = groups[idx]
                group.startIndex = newValue
                groups[idx] = group
            } else {
                startIndex = newValue
            }
            refreshPlannedNames()
        }
    }

    var activePadWidth: Int {
        get { activeGroup?.padWidth ?? padWidth }
        set {
            if let idx = activeGroupIndex {
                var group = groups[idx]
                group.padWidth = newValue
                groups[idx] = group
            } else {
                padWidth = newValue
            }
            refreshPlannedNames()
        }
    }

    // MARK: - Recents

    private static func loadRecentFolders(from defaults: UserDefaults) -> [URL] {
        let paths = defaults.stringArray(forKey: "recentFolders") ?? []
        return paths.map { URL(fileURLWithPath: $0) }.filter {
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: $0.path, isDirectory: &isDir) && isDir.boolValue
        }
    }

    private func persistRecentFolders() {
        UserDefaults.standard.set(recentFolders.map(\.path), forKey: recentFoldersKey)
    }

    func rememberFolder(_ url: URL) {
        var next = recentFolders.filter { $0.standardizedFileURL != url.standardizedFileURL }
        next.insert(url, at: 0)
        if next.count > maxRecentFolders {
            next = Array(next.prefix(maxRecentFolders))
        }
        recentFolders = next
        persistRecentFolders()
    }

    func removeRecentFolder(_ url: URL) {
        recentFolders.removeAll { $0.standardizedFileURL == url.standardizedFileURL }
        persistRecentFolders()
    }

    func clearRecentFolders() {
        recentFolders = []
        persistRecentFolders()
    }

    // MARK: - Folder

    func openFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "打开"
        panel.message = "选择包含图片的文件夹"
        // Start the panel at the folder currently being viewed (or its parent).
        if let folderURL {
            panel.directoryURL = folderURL
        } else if let recent = recentFolders.first {
            panel.directoryURL = recent
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadFolder(url)
    }

    /// Open the current folder in Finder (macOS: 「在 Finder 中显示」).
    func revealFolderInFinder() {
        guard let folderURL else {
            lastMessage = "尚未打开文件夹"
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([folderURL])
    }

    func loadFolder(_ url: URL) {
        do {
            let loaded = try ImageLoader.loadImages(from: url)
            ThumbnailCache.shared.clear()
            folderURL = url
            rememberFolder(url)
            items = loaded
            initialOrderIDs = loaded.map(\.id)
            ungroupedIDs = loaded.map(\.id)
            groups = []
            activeGroupID = nil
            selectedIDs = []
            focusedID = nil
            anchorID = nil
            cancelInlineRename()
            isDirty = false
            projectFileExists = GroupPersistence.exists(in: url)
            refreshPlannedNames()
            ThumbnailCache.shared.prewarm(urls: loaded.map(\.url), maxPixelSize: 96)
            if loaded.isEmpty {
                lastMessage = "该文件夹没有找到支持的图片"
            } else if projectFileExists {
                lastMessage = "已加载 \(loaded.count) 张图片 · 发现分组文件，可点「载入分组」"
            } else {
                lastMessage = "已加载 \(loaded.count) 张图片"
            }
        } catch {
            lastMessage = "读取失败：\(error.localizedDescription)"
        }
    }

    /// Reload images from disk and rematch current in-memory groups by filename.
    func refreshFolder() {
        guard let folder = folderURL else {
            lastMessage = "尚未打开文件夹"
            return
        }
        do {
            let snapshot = makeFilenameSnapshot()
            let loaded = try ImageLoader.loadImages(from: folder)
            ThumbnailCache.shared.clear()
            items = loaded
            initialOrderIDs = loaded.map(\.id)
            applyFilenameSnapshot(snapshot, nameMap: [:])
            projectFileExists = GroupPersistence.exists(in: folder)
            selectedIDs = []
            focusedID = displayedItems.first?.id
            anchorID = nil
            markDirty()
            ThumbnailCache.shared.prewarm(urls: loaded.map(\.url), maxPixelSize: 96)
            lastMessage = "已刷新 · \(loaded.count) 张图片"
        } catch {
            lastMessage = "刷新失败：\(error.localizedDescription)"
        }
    }

    // MARK: - Project save / load

    var canSaveOrLoadProject: Bool {
        folderURL != nil && !items.isEmpty
    }

    func saveProject() {
        guard let folder = folderURL else {
            lastMessage = "尚未打开文件夹"
            return
        }
        do {
            let project = makeProjectFile()
            try GroupPersistence.save(project, to: folder)
            projectFileExists = true
            lastMessage = "已保存完整操作计划 · \(project.totalFiles) 项，将改名 \(project.changingFiles) 项 → \(GroupPersistence.fileName)"
        } catch {
            lastMessage = "保存失败：\(error.localizedDescription)"
        }
    }

    func loadProject() {
        guard let folder = folderURL else {
            lastMessage = "尚未打开文件夹"
            return
        }
        do {
            let project = try GroupPersistence.load(from: folder)
            applyProjectFile(project)
            projectFileExists = true
            selectedIDs = []
            focusedID = displayedItems.first?.id
            anchorID = nil
            markDirty()
            lastMessage = "已载入分组 · \(groups.count) 个组"
        } catch {
            lastMessage = "载入失败：\(error.localizedDescription)"
        }
    }

    private func makeProjectFile() -> GroupPersistence.ProjectFile {
        let map = itemMap
        let fileName = { (id: UUID) -> String? in map[id]?.displayName }
        let plan = buildFullPlan()
        let plannedByID = Dictionary(uniqueKeysWithValues: plan.map { ($0.id, $0) })

        func namingSettings(
            prefix: String,
            pattern: RenamePattern,
            start: Int,
            pad: Int
        ) -> GroupPersistence.NamingSettings {
            GroupPersistence.NamingSettings(
                namePrefix: prefix,
                renamePattern: pattern.rawValue,
                startIndex: start,
                padWidth: pad
            )
        }

        func stage(
            id: UUID?,
            name: String,
            kind: String,
            itemIDs: [UUID],
            naming: GroupPersistence.NamingSettings
        ) -> GroupPersistence.Stage {
            let names = itemIDs.compactMap(fileName)
            let planned = itemIDs.compactMap { plannedByID[$0]?.toName }
            return GroupPersistence.Stage(
                id: id,
                name: name,
                kind: kind,
                naming: naming,
                fileNames: names,
                plannedNames: planned
            )
        }

        var stages: [GroupPersistence.Stage] = []
        for group in groups {
            stages.append(
                stage(
                    id: group.id,
                    name: group.name,
                    kind: "group",
                    itemIDs: group.itemIDs,
                    naming: namingSettings(
                        prefix: group.namePrefix,
                        pattern: group.renamePattern,
                        start: group.startIndex,
                        pad: group.padWidth
                    )
                )
            )
        }
        stages.append(
            stage(
                id: nil,
                name: "未分组",
                kind: "ungrouped",
                itemIDs: ungroupedIDs,
                naming: namingSettings(
                    prefix: namePrefix,
                    pattern: renamePattern,
                    start: startIndex,
                    pad: padWidth
                )
            )
        )

        // Flatten rename plan in execution order with stage labels.
        var renameSteps: [GroupPersistence.RenameStep] = []
        var globalIndex = 0
        for stageItem in stages {
            for (offset, from) in stageItem.fileNames.enumerated() {
                let to = stageItem.plannedNames.indices.contains(offset)
                    ? stageItem.plannedNames[offset]
                    : from
                renameSteps.append(
                    GroupPersistence.RenameStep(
                        index: globalIndex,
                        stageName: stageItem.name,
                        from: from,
                        to: to,
                        willChange: from != to
                    )
                )
                globalIndex += 1
            }
        }

        let savedGroups = groups.map { group in
            GroupPersistence.SavedGroup(
                id: group.id,
                name: group.name,
                fileNames: group.itemIDs.compactMap(fileName),
                naming: namingSettings(
                    prefix: group.namePrefix,
                    pattern: group.renamePattern,
                    start: group.startIndex,
                    pad: group.padWidth
                )
            )
        }

        return GroupPersistence.ProjectFile(
            version: 2,
            savedAt: Date(),
            description: "PicSort 完整操作计划：分组顺序、组内排序、命名规则，以及执行重命名时的 from→to 步骤。",
            stages: stages,
            renamePlan: renameSteps,
            totalFiles: renameSteps.count,
            changingFiles: renameSteps.filter(\.willChange).count,
            ungroupedFileNames: ungroupedIDs.compactMap(fileName),
            ungroupedNaming: namingSettings(
                prefix: namePrefix,
                pattern: renamePattern,
                start: startIndex,
                pad: padWidth
            ),
            groups: savedGroups
        )
    }

    private func applyProjectFile(_ project: GroupPersistence.ProjectFile) {
        let normalized = GroupPersistence.normalizedGroups(from: project)
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.displayName, $0) })
        let resolve: ([String]) -> [UUID] = { names in
            names.compactMap { byName[$0]?.id }
        }

        namePrefix = normalized.ungroupedNaming.namePrefix
        renamePattern = RenamePattern(rawValue: normalized.ungroupedNaming.renamePattern) ?? .padded
        startIndex = normalized.ungroupedNaming.startIndex
        padWidth = normalized.ungroupedNaming.padWidth

        groups = normalized.groups.map { saved in
            StagingGroup(
                id: saved.id,
                name: saved.name,
                itemIDs: resolve(saved.fileNames),
                namePrefix: saved.naming.namePrefix,
                renamePattern: RenamePattern(rawValue: saved.naming.renamePattern) ?? .padded,
                startIndex: saved.naming.startIndex,
                padWidth: saved.naming.padWidth
            )
        }

        let assigned = Set(groups.flatMap(\.itemIDs))
        var ungrouped = resolve(normalized.ungroupedFileNames).filter { !assigned.contains($0) }
        let leftovers = items.map(\.id).filter { !assigned.contains($0) && !ungrouped.contains($0) }
        ungrouped.append(contentsOf: leftovers)
        ungroupedIDs = ungrouped
        activeGroupID = groups.first?.id
    }

    private struct FilenameSnapshot {
        var ungroupedNames: [String]
        var groups: [(id: UUID, name: String, names: [String], naming: GroupPersistence.NamingSettings)]
        var ungroupedNaming: GroupPersistence.NamingSettings
    }

    private func makeFilenameSnapshot() -> FilenameSnapshot {
        let map = itemMap
        let nameOf = { (id: UUID) -> String? in map[id]?.displayName }
        return FilenameSnapshot(
            ungroupedNames: ungroupedIDs.compactMap(nameOf),
            groups: groups.map {
                (
                    $0.id,
                    $0.name,
                    $0.itemIDs.compactMap(nameOf),
                    GroupPersistence.NamingSettings(
                        namePrefix: $0.namePrefix,
                        renamePattern: $0.renamePattern.rawValue,
                        startIndex: $0.startIndex,
                        padWidth: $0.padWidth
                    )
                )
            },
            ungroupedNaming: GroupPersistence.NamingSettings(
                namePrefix: namePrefix,
                renamePattern: renamePattern.rawValue,
                startIndex: startIndex,
                padWidth: padWidth
            )
        )
    }

    /// Rematch groups after reload. `nameMap` maps old filename → new filename (identity if absent).
    private func applyFilenameSnapshot(_ snapshot: FilenameSnapshot, nameMap: [String: String], resetGroupPrefixes: Bool = false) {
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.displayName, $0) })
        let resolve: ([String]) -> [UUID] = { names in
            names.compactMap { old in
                let current = nameMap[old] ?? old
                return byName[current]?.id
            }
        }

        namePrefix = snapshot.ungroupedNaming.namePrefix
        renamePattern = RenamePattern(rawValue: snapshot.ungroupedNaming.renamePattern) ?? .padded
        startIndex = snapshot.ungroupedNaming.startIndex
        padWidth = snapshot.ungroupedNaming.padWidth

        groups = snapshot.groups.map { saved in
            let prefix = resetGroupPrefixes
                ? Self.defaultPrefix(forGroupName: saved.name)
                : saved.naming.namePrefix
            return StagingGroup(
                id: saved.id,
                name: saved.name,
                itemIDs: resolve(saved.names),
                namePrefix: prefix,
                renamePattern: RenamePattern(rawValue: saved.naming.renamePattern) ?? .padded,
                startIndex: saved.naming.startIndex,
                padWidth: saved.naming.padWidth
            )
        }

        let assigned = Set(groups.flatMap(\.itemIDs))
        var ungrouped = resolve(snapshot.ungroupedNames).filter { !assigned.contains($0) }
        let leftovers = items.map(\.id).filter { !assigned.contains($0) && !Set(ungrouped).contains($0) }
        ungrouped.append(contentsOf: leftovers)
        ungroupedIDs = ungrouped

        if let activeGroupID, groups.contains(where: { $0.id == activeGroupID }) {
            // keep
        } else {
            self.activeGroupID = nil
        }
    }

    // MARK: - Groups

    @discardableResult
    func createGroup(named name: String? = nil) -> StagingGroup {
        let index = groups.count + 1
        let groupName = name ?? "组 \(index)"
        let group = StagingGroup(
            name: groupName,
            namePrefix: Self.defaultPrefix(forGroupName: groupName),
            renamePattern: renamePattern,
            startIndex: startIndex,
            padWidth: padWidth
        )
        groups.append(group)
        activeGroupID = group.id
        markDirty()
        lastMessage = "已创建「\(group.name)」"
        return group
    }

    func deleteGroup(_ id: UUID) {
        guard let idx = groups.firstIndex(where: { $0.id == id }) else { return }
        let removed = groups.remove(at: idx)
        ungroupedIDs.append(contentsOf: removed.itemIDs)
        if activeGroupID == id {
            activeGroupID = nil
        }
        markDirty()
    }

    func renameGroup(_ id: UUID, to name: String) {
        guard let idx = groups.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var group = groups[idx]
        let oldDefault = Self.defaultPrefix(forGroupName: group.name)
        group.name = trimmed
        // Keep prefix in sync when it was still the previous default `组名-`.
        if group.namePrefix == oldDefault || group.namePrefix.isEmpty {
            group.namePrefix = Self.defaultPrefix(forGroupName: trimmed)
        }
        groups[idx] = group
        refreshPlannedNames()
    }

    func selectPool(groupID: UUID?) {
        activeGroupID = groupID
        selectedIDs = []
        focusedID = displayedItems.first?.id
        anchorID = nil
    }

    func moveGroup(from source: IndexSet, to destination: Int) {
        groups.move(fromOffsets: source, toOffset: destination)
        markDirty()
    }

    func reorderGroups(draggedID: UUID, before targetID: UUID?) {
        guard let from = groups.firstIndex(where: { $0.id == draggedID }) else { return }
        var next = groups
        let moving = next.remove(at: from)
        if let targetID, let to = next.firstIndex(where: { $0.id == targetID }) {
            next.insert(moving, at: to)
        } else {
            next.append(moving)
        }
        groups = next
        markDirty()
    }

    func addIDs(_ ids: [UUID], toGroup groupID: UUID) {
        guard !ids.isEmpty, groups.contains(where: { $0.id == groupID }) else { return }
        let idSet = Set(ids)
        let ordered = ids.filter { itemMap[$0] != nil }
        guard !ordered.isEmpty else { return }

        ungroupedIDs.removeAll { idSet.contains($0) }
        groups = groups.map { group in
            var copy = group
            if copy.id == groupID {
                var target = copy.itemIDs.filter { !idSet.contains($0) }
                target.append(contentsOf: ordered)
                copy.itemIDs = target
            } else {
                copy.itemIDs.removeAll { idSet.contains($0) }
            }
            return copy
        }
        markDirty()
        let name = groups.first { $0.id == groupID }?.name ?? "组"
        lastMessage = "已将 \(ordered.count) 项加入「\(name)」"
    }

    func addSelectionToGroup(_ groupID: UUID) {
        addIDs(Array(selectedIDs), toGroup: groupID)
    }

    func addSelectionToActiveGroup() {
        guard let activeGroupID else {
            lastMessage = "请先选择一个暂存组"
            return
        }
        addIDs(Array(selectedIDs), toGroup: activeGroupID)
    }

    func removeIDsFromGroups(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        let idSet = Set(ids)
        groups = groups.map { group in
            var copy = group
            copy.itemIDs.removeAll { idSet.contains($0) }
            return copy
        }
        let existing = Set(ungroupedIDs)
        let toAppend = ids.filter { itemMap[$0] != nil && !existing.contains($0) }
        ungroupedIDs.append(contentsOf: toAppend)
        markDirty()
    }

    func removeSelectionFromGroup() {
        removeIDsFromGroups(Array(selectedIDs))
        lastMessage = "已移回未分组"
    }

    func groupID(containing itemID: UUID) -> UUID? {
        groups.first { $0.itemIDs.contains(itemID) }?.id
    }

    // MARK: - Selection

    func selectSingle(_ id: UUID) {
        selectedIDs = [id]
        focusedID = id
        anchorID = id
    }

    func toggleSelection(_ id: UUID) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
            if focusedID == id {
                focusedID = selectedIDs.first
            }
        } else {
            selectedIDs.insert(id)
            focusedID = id
        }
        anchorID = id
    }

    func selectRange(to id: UUID) {
        let list = displayedItems
        guard let anchor = anchorID,
              let from = list.firstIndex(where: { $0.id == anchor }),
              let to = list.firstIndex(where: { $0.id == id }) else {
            selectSingle(id)
            return
        }
        let range = from <= to ? from...to : to...from
        selectedIDs = Set(list[range].map(\.id))
        focusedID = id
    }

    func handleClick(_ id: UUID, modifiers: NSEvent.ModifierFlags) {
        if modifiers.contains(.command) {
            toggleSelection(id)
        } else if modifiers.contains(.shift) {
            selectRange(to: id)
        } else {
            selectSingle(id)
        }
    }

    func selectAll() {
        selectedIDs = Set(displayedItems.map(\.id))
        focusedID = displayedItems.first?.id
    }

    func clearSelection() {
        selectedIDs = []
        focusedID = nil
    }

    // MARK: - Delete

    var canDeleteSelection: Bool {
        !selectedIDs.isEmpty
    }

    func prepareDeleteSelection() {
        guard canDeleteSelection else { return }
        showDeleteConfirm = true
    }

    /// Moves selected files to Trash and removes them from the session.
    func deleteSelection() {
        let ids = Array(selectedIDs)
        guard !ids.isEmpty else { return }
        let map = itemMap
        let targets = ids.compactMap { map[$0] }
        guard !targets.isEmpty else { return }

        var successIDs = Set<UUID>()
        var failCount = 0
        for item in targets {
            do {
                var resulting: NSURL?
                try FileManager.default.trashItem(at: item.url, resultingItemURL: &resulting)
                successIDs.insert(item.id)
            } catch {
                failCount += 1
            }
        }

        items.removeAll { successIDs.contains($0.id) }
        ungroupedIDs.removeAll { successIDs.contains($0) }
        groups = groups.map { group in
            var copy = group
            copy.itemIDs.removeAll { successIDs.contains($0) }
            return copy
        }
        initialOrderIDs.removeAll { successIDs.contains($0) }
        selectedIDs.subtract(successIDs)
        if let focusedID, successIDs.contains(focusedID) {
            self.focusedID = displayedItems.first?.id
        }
        showDeleteConfirm = false
        markDirty()

        if failCount == 0 {
            lastMessage = "已将 \(successIDs.count) 个文件移到废纸篓"
        } else {
            lastMessage = "已删除 \(successIDs.count) 个，失败 \(failCount) 个"
        }
    }

    // MARK: - Sort (within active pool)

    func applyFileSort() {
        let map = itemMap
        var ids = currentOrderedIDs()
        ids.sort { a, b in
            guard let lhs = map[a], let rhs = map[b] else { return false }
            return ImageLoader.compare(lhs, rhs, key: fileSortKey, ascending: fileSortAscending) == .orderedAscending
        }
        setCurrentOrderedIDs(ids)
        markDirty()
        let dir = fileSortAscending ? "升序" : "降序"
        lastMessage = "已按\(fileSortKey.title)\(dir)排列当前池"
    }

    func setFileSortKey(_ key: FileSortKey) {
        fileSortKey = key
        applyFileSort()
    }

    func toggleFileSortDirection() {
        fileSortAscending.toggle()
        applyFileSort()
    }

    func setFileSortAscending(_ ascending: Bool) {
        fileSortAscending = ascending
        applyFileSort()
    }

    // MARK: - Reorder (within active pool)

    private func currentOrderedIDs() -> [UUID] {
        if let idx = activeGroupIndex {
            return groups[idx].itemIDs
        }
        return ungroupedIDs
    }

    private func setCurrentOrderedIDs(_ ids: [UUID]) {
        if let idx = activeGroupIndex {
            var group = groups[idx]
            group.itemIDs = ids
            groups[idx] = group
        } else {
            ungroupedIDs = ids
        }
    }

    func markDirty() {
        // Dirty if order changed OR any grouping exists (grouping implies intent to rename differently).
        let flat = groups.flatMap(\.itemIDs) + ungroupedIDs
        let orderChanged = flat != initialOrderIDs
        let grouped = groups.contains { !$0.itemIDs.isEmpty }
        isDirty = orderChanged || grouped
        // Defer rename preview rebuild so drop/reorder UI can settle first.
        schedulePlannedNamesRefresh()
    }

    private var plannedNamesRefreshTask: Task<Void, Never>?

    private func schedulePlannedNamesRefresh() {
        plannedNamesRefreshTask?.cancel()
        plannedNamesRefreshTask = Task { @MainActor in
            // Yield past the current frame so LazyVGrid can apply the new order first.
            await Task.yield()
            guard !Task.isCancelled else { return }
            refreshPlannedNames()
        }
    }

    func markDirtyIfNeeded() {
        markDirty()
    }

    func moveSelectionToTop() {
        guard !selectedIDs.isEmpty else { return }
        let ids = currentOrderedIDs()
        let moving = ids.filter { selectedIDs.contains($0) }
        let remaining = ids.filter { !selectedIDs.contains($0) }
        setCurrentOrderedIDs(moving + remaining)
        markDirty()
    }

    func moveSelectionToBottom() {
        guard !selectedIDs.isEmpty else { return }
        let ids = currentOrderedIDs()
        let moving = ids.filter { selectedIDs.contains($0) }
        let remaining = ids.filter { !selectedIDs.contains($0) }
        setCurrentOrderedIDs(remaining + moving)
        markDirty()
    }

    func moveSelectionUp() {
        guard !selectedIDs.isEmpty else { return }
        var next = currentOrderedIDs()
        let indices = next.indices.filter { selectedIDs.contains(next[$0]) }.sorted()
        for index in indices {
            guard index > 0, !selectedIDs.contains(next[index - 1]) else { continue }
            next.swapAt(index, index - 1)
        }
        setCurrentOrderedIDs(next)
        markDirty()
    }

    func moveSelectionDown() {
        guard !selectedIDs.isEmpty else { return }
        var next = currentOrderedIDs()
        let indices = next.indices.filter { selectedIDs.contains(next[$0]) }.sorted(by: >)
        for index in indices {
            guard index < next.count - 1, !selectedIDs.contains(next[index + 1]) else { continue }
            next.swapAt(index, index + 1)
        }
        setCurrentOrderedIDs(next)
        markDirty()
    }

    func moveItem(from source: IndexSet, to destination: Int) {
        var next = currentOrderedIDs()
        next.move(fromOffsets: source, toOffset: destination)
        setCurrentOrderedIDs(next)
        markDirty()
    }

    func reorderByDragging(draggedIDs: [UUID], to targetID: UUID?, placeBefore: Bool) {
        guard !draggedIDs.isEmpty else { return }
        let idSet = Set(draggedIDs)
        let ids = currentOrderedIDs()
        let moving = ids.filter { idSet.contains($0) }
        var remaining = ids.filter { !idSet.contains($0) }

        if let targetID, let targetIndex = remaining.firstIndex(of: targetID) {
            let insertAt = placeBefore ? targetIndex : targetIndex + 1
            remaining.insert(contentsOf: moving, at: insertAt)
        } else {
            remaining.append(contentsOf: moving)
        }
        setCurrentOrderedIDs(remaining)
        selectedIDs = idSet
        markDirty()
    }

    func moveIDs(_ draggedIDs: [UUID], toInsertionIndex destination: Int) {
        guard !draggedIDs.isEmpty else { return }
        let idSet = Set(draggedIDs)
        let ids = currentOrderedIDs()
        let moving = ids.filter { idSet.contains($0) }
        var remaining = ids.filter { !idSet.contains($0) }

        var adjusted = destination
        for (idx, id) in ids.enumerated() where idx < destination && idSet.contains(id) {
            adjusted -= 1
        }
        adjusted = max(0, min(adjusted, remaining.count))
        remaining.insert(contentsOf: moving, at: adjusted)
        setCurrentOrderedIDs(remaining)
        selectedIDs = idSet
        if focusedID == nil || !(focusedID.map { idSet.contains($0) } ?? false) {
            focusedID = moving.first
        }
        markDirty()
    }

    // MARK: - Convert

    var convertOptions: ConvertOptions {
        ConvertOptions(
            format: convertFormat,
            quality: convertQuality,
            resizeMode: convertResizeMode,
            resizePercent: convertResizePercent,
            maxWidth: convertMaxWidth,
            maxHeight: convertMaxHeight,
            destination: convertDestination
        )
    }

    var convertTargetItems: [ImageItem] {
        switch pendingConvertScope {
        case .selection:
            let selected = selectedItems
            return selected.isEmpty ? displayedItems : selected
        case .allDisplayed:
            return displayedItems
        }
    }

    var canConvert: Bool {
        !displayedItems.isEmpty && !isConverting && folderURL != nil
            && (convertDestination != .customFolder || convertCustomFolderURL != nil)
    }

    var convertDestinationDescription: String {
        guard let folder = folderURL else { return "（未打开文件夹）" }
        switch convertDestination {
        case .currentFolder:
            return folder.path
        case .subfolder:
            return folder.appendingPathComponent(ImageConvertService.subfolderName).path
        case .customFolder:
            return convertCustomFolderURL?.path ?? "（未选择）"
        }
    }

    func chooseConvertCustomFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "选择"
        panel.message = "选择转换输出文件夹"
        if let current = convertCustomFolderURL {
            panel.directoryURL = current
        } else if let folder = folderURL {
            panel.directoryURL = folder
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        convertCustomFolderURL = url
        UserDefaults.standard.set(url.path, forKey: "convertCustomFolderPath")
        convertDestination = .customFolder
    }

    var convertResizeSummary: String {
        switch convertResizeMode {
        case .none:
            return "原尺寸"
        case .percent:
            return "\(convertResizePercent)%"
        case .max:
            let w = convertMaxWidth > 0 ? "\(convertMaxWidth)" : "—"
            let h = convertMaxHeight > 0 ? "\(convertMaxHeight)" : "—"
            return "最大 \(w)x\(h)"
        }
    }

    var convertQualitySummary: String? {
        guard convertFormat.supportsQuality else { return nil }
        return "\(Int((convertQuality * 100).rounded()))%"
    }

    func prepareConvert(scope: ConvertScope) {
        pendingConvertScope = scope
        let targets = convertTargetItems
        guard !targets.isEmpty else {
            lastMessage = "没有可转换的图片"
            return
        }
        if convertDestination == .customFolder, convertCustomFolderURL == nil {
            chooseConvertCustomFolder()
            guard convertCustomFolderURL != nil else {
                lastMessage = "请先选择输出文件夹"
                return
            }
        }
        pendingConvertSourceBytes = ImageConvertService.totalFileBytes(for: targets)
        showConvertConfirm = true
    }

    func executeConvert() {
        guard let folder = folderURL else { return }
        let targets = convertTargetItems
        guard !targets.isEmpty else {
            lastMessage = "没有可转换的图片"
            return
        }
        showConvertConfirm = false
        convertTask?.cancel()
        isConverting = true
        convertProgress = (0, targets.count)
        lastMessage = "转换中 0/\(targets.count)…"

        let options = convertOptions
        let custom = convertCustomFolderURL
        let progressBox = ConvertProgressBox()

        convertTask = Task { @MainActor in
            let progressTask = Task { @MainActor in
                while !Task.isCancelled {
                    let snapshot = progressBox.snapshot()
                    convertProgress = snapshot
                    lastMessage = "转换中 \(snapshot.done)/\(snapshot.total)…"
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }

            let result: Result<ConvertJobResult, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    let job = try ImageConvertService.convert(
                        items: targets,
                        folderURL: folder,
                        options: options,
                        customFolderURL: custom
                    ) { done, total in
                        progressBox.update(done: done, total: total)
                    }
                    return .success(job)
                } catch {
                    return .failure(error)
                }
            }.value

            progressTask.cancel()
            guard !Task.isCancelled else {
                isConverting = false
                return
            }

            isConverting = false
            switch result {
            case .success(let job):
                lastJobKind = .convert
                lastConvertResult = job
                var parts: [String] = []
                if job.converted > 0 { parts.append("成功 \(job.converted)") }
                if job.skipped > 0 { parts.append("跳过 \(job.skipped)") }
                if job.failed > 0 { parts.append("失败 \(job.failed)") }
                if job.converted > 0 {
                    parts.append(ByteFormat.signedDelta(-job.savedBytes))
                }
                lastMessage = parts.isEmpty ? "无文件被转换" : "转换完成：\(parts.joined(separator: " · "))"
                if let firstError = job.errors.first, job.failed > 0 {
                    lastMessage = (lastMessage ?? "") + " · \(firstError)"
                }
                if job.wroteBesideSources, job.converted > 0 {
                    refreshFolder()
                }
                showConvertResult = true
            case .failure(let error):
                lastMessage = "转换失败：\(error.localizedDescription)"
            }
        }
    }

    // MARK: - Edge crop (standalone)

    var edgeCropInsets: EdgeCropInsets {
        EdgeCropInsets(
            top: max(0, convertCropTop),
            right: max(0, convertCropRight),
            bottom: max(0, convertCropBottom),
            left: max(0, convertCropLeft)
        )
    }

    var edgeCropSummary: String { edgeCropInsets.summary }

    /// Uniform "四周" crop binding — writes all four sides.
    var edgeCropAllBinding: Binding<Int> {
        Binding(
            get: {
                let c = self.edgeCropInsets
                return c.isUniform ? c.top : max(c.top, c.right, c.bottom, c.left)
            },
            set: { value in
                let v = max(0, value)
                self.convertCropTop = v
                self.convertCropRight = v
                self.convertCropBottom = v
                self.convertCropLeft = v
            }
        )
    }

    /// Probe image used inside the crop sheet (focused, else first target).
    var edgeCropProbeItem: ImageItem? {
        focusedItem ?? convertTargetItems.first
    }

    var canEdgeCrop: Bool {
        !displayedItems.isEmpty && !isConverting && folderURL != nil
    }

    var canExecuteEdgeCrop: Bool {
        canEdgeCrop && !edgeCropInsets.isEmpty && !convertTargetItems.isEmpty
    }

    func prepareEdgeCrop(scope: ConvertScope) {
        pendingConvertScope = scope
        let targets = convertTargetItems
        guard !targets.isEmpty else {
            lastMessage = "没有可裁切的图片"
            return
        }
        pendingConvertSourceBytes = ImageConvertService.totalFileBytes(for: targets)
        showCropConfirm = true
    }

    func executeEdgeCrop() {
        guard let folder = folderURL else { return }
        let targets = convertTargetItems
        let insets = edgeCropInsets
        guard !targets.isEmpty, !insets.isEmpty else {
            lastMessage = edgeCropInsets.isEmpty ? "请先设置要裁切的边缘像素" : "没有可裁切的图片"
            return
        }
        showCropConfirm = false
        convertTask?.cancel()
        isConverting = true
        convertProgress = (0, targets.count)
        lastMessage = "裁切中 0/\(targets.count)…"

        let progressBox = ConvertProgressBox()

        convertTask = Task { @MainActor in
            let progressTask = Task { @MainActor in
                while !Task.isCancelled {
                    let snapshot = progressBox.snapshot()
                    convertProgress = snapshot
                    lastMessage = "裁切中 \(snapshot.done)/\(snapshot.total)…"
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }

            let result: Result<ConvertJobResult, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    let job = try ImageConvertService.cropEdgesInPlace(
                        items: targets,
                        folderURL: folder,
                        insets: insets
                    ) { done, total in
                        progressBox.update(done: done, total: total)
                    }
                    return .success(job)
                } catch {
                    return .failure(error)
                }
            }.value

            progressTask.cancel()
            guard !Task.isCancelled else {
                isConverting = false
                return
            }

            isConverting = false
            switch result {
            case .success(let job):
                lastJobKind = .edgeCrop
                lastConvertResult = job
                var parts: [String] = []
                if job.converted > 0 { parts.append("成功 \(job.converted)") }
                if job.failed > 0 { parts.append("失败 \(job.failed)") }
                if job.converted > 0 {
                    parts.append(ByteFormat.signedDelta(-job.savedBytes))
                }
                lastMessage = parts.isEmpty ? "无文件被裁切" : "裁切完成并已替换原图：\(parts.joined(separator: " · "))"
                if let firstError = job.errors.first, job.failed > 0 {
                    lastMessage = (lastMessage ?? "") + " · \(firstError)"
                }
                if job.converted > 0 {
                    refreshFolder()
                }
                showConvertResult = true
            case .failure(let error):
                lastMessage = "裁切失败：\(error.localizedDescription)"
            }
        }
    }

    var canDeleteConvertedSources: Bool {
        // In-place crop already replaced originals — nothing to delete.
        guard lastJobKind != .edgeCrop else { return false }
        guard let result = lastConvertResult else { return false }
        return !result.records.isEmpty
    }

    func prepareDeleteConvertedSources() {
        guard canDeleteConvertedSources else { return }
        showDeleteConvertedSourcesConfirm = true
    }

    /// Trash source files that were successfully converted in the last job.
    func deleteConvertedSources() {
        guard let result = lastConvertResult else { return }
        showDeleteConvertedSourcesConfirm = false
        let records = result.records
        guard !records.isEmpty else { return }

        var successIDs = Set<UUID>()
        var successURLs = Set<URL>()
        var failCount = 0

        for record in records {
            do {
                var resulting: NSURL?
                try FileManager.default.trashItem(at: record.sourceURL, resultingItemURL: &resulting)
                successIDs.insert(record.id)
                successURLs.insert(record.sourceURL.standardizedFileURL)
            } catch {
                failCount += 1
            }
        }

        // Also match by URL in case refresh assigned new IDs
        let urlMatchedIDs = Set(items.filter { successURLs.contains($0.url.standardizedFileURL) }.map(\.id))
        let removeIDs = successIDs.union(urlMatchedIDs)

        if !removeIDs.isEmpty {
            items.removeAll { removeIDs.contains($0.id) }
            ungroupedIDs.removeAll { removeIDs.contains($0) }
            groups = groups.map { group in
                var copy = group
                copy.itemIDs.removeAll { removeIDs.contains($0) }
                return copy
            }
            initialOrderIDs.removeAll { removeIDs.contains($0) }
            selectedIDs.subtract(removeIDs)
            if let focusedID, removeIDs.contains(focusedID) {
                self.focusedID = displayedItems.first?.id
            }
            markDirty()
        }

        // Drop deleted records from result so button disables
        var updated = result
        updated.records.removeAll { successURLs.contains($0.sourceURL.standardizedFileURL) || successIDs.contains($0.id) }
        lastConvertResult = updated

        let deleted = records.count - failCount
        if failCount == 0 {
            lastMessage = "已将 \(deleted) 个原文件移到废纸篓"
        } else {
            lastMessage = "已删除原文件 \(deleted) 个，失败 \(failCount) 个"
        }

        // If outputs were elsewhere, still fine; if beside sources, optional refresh
        if result.wroteBesideSources {
            refreshFolder()
        }
    }

    // MARK: - Rename

    var canInlineRename: Bool {
        inlineRenameID == nil
            && (focusedItem != nil || selectedIDs.count == 1)
    }

    func beginInlineRename() {
        guard inlineRenameID == nil else { return }
        let item: ImageItem?
        if let focusedItem {
            item = focusedItem
        } else if selectedIDs.count == 1, let id = selectedIDs.first {
            item = itemMap[id]
        } else {
            item = nil
        }
        guard let item else {
            lastMessage = "请先选中一张图片"
            return
        }
        selectSingle(item.id)
        inlineRenameID = item.id
        inlineRenameText = item.baseName
    }

    func cancelInlineRename() {
        inlineRenameID = nil
        inlineRenameText = ""
    }

    @discardableResult
    func commitInlineRename() -> Bool {
        guard let id = inlineRenameID,
              let item = itemMap[id] else {
            cancelInlineRename()
            return false
        }
        let trimmed = inlineRenameText.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { cancelInlineRename() }
        guard !trimmed.isEmpty else {
            lastMessage = "文件名不能为空"
            return false
        }
        guard !trimmed.contains("/"), !trimmed.contains(":"), !trimmed.contains("\0") else {
            lastMessage = "文件名包含非法字符"
            return false
        }
        // Keep extension; user edits basename only.
        let ext = item.fileExtension.isEmpty ? "" : ".\(item.fileExtension)"
        let newName = trimmed + ext
        guard newName != item.displayName else { return true }

        let dest = item.url.deletingLastPathComponent().appendingPathComponent(newName)
        if FileManager.default.fileExists(atPath: dest.path) {
            lastMessage = "已存在同名文件「\(newName)」"
            return false
        }
        do {
            try FileManager.default.moveItem(at: item.url, to: dest)
            if let idx = items.firstIndex(where: { $0.id == id }) {
                let values = try? dest.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                items[idx] = item.withFileURL(
                    dest,
                    fileSize: values?.fileSize.map(Int64.init) ?? item.fileSize,
                    modificationDate: values?.contentModificationDate ?? Date()
                )
            }
            refreshPlannedNames()
            lastMessage = "已重命名为 \(newName)"
            return true
        } catch {
            lastMessage = "重命名失败：\(error.localizedDescription)"
            return false
        }
    }

    func prepareExecute() {
        pendingPlan = buildFullPlan().filter { $0.fromName != $0.toName }
        guard !pendingPlan.isEmpty else {
            lastMessage = "当前顺序与命名规则无需改动"
            return
        }
        showRenameConfirm = true
    }

    func executeRename() {
        guard let folder = folderURL else { return }
        let plan = buildFullPlan()
        let snapshot = makeFilenameSnapshot()
        let nameMap = Dictionary(uniqueKeysWithValues: plan.map { ($0.fromName, $0.toName) })
        let changedCount = plan.filter { $0.fromName != $0.toName }.count

        do {
            try RenameService.execute(plan: plan)
            ThumbnailCache.shared.clear()
            let loaded = try ImageLoader.loadImages(from: folder)
            items = loaded
            initialOrderIDs = loaded.map(\.id)
            // Rematch groups with new filenames; reset each group's prefix to `组名-`.
            applyFilenameSnapshot(snapshot, nameMap: nameMap, resetGroupPrefixes: true)
            selectedIDs = []
            focusedID = displayedItems.first?.id
            anchorID = nil
            refreshPlannedNames()
            try GroupPersistence.save(makeProjectFile(), to: folder)
            projectFileExists = true
            isDirty = false
            ThumbnailCache.shared.prewarm(urls: loaded.map(\.url), maxPixelSize: 96)
            lastMessage = "已重命名 \(changedCount) 个文件，分组已按新文件名回填并保存"
            showRenameConfirm = false
        } catch {
            lastMessage = "重命名失败：\(error.localizedDescription)"
        }
    }

    func resetOrder() {
        guard !initialOrderIDs.isEmpty else { return }
        groups = []
        activeGroupID = nil
        ungroupedIDs = initialOrderIDs
        isDirty = false
        refreshPlannedNames()
        lastMessage = "已恢复为打开时的顺序并清空暂存组"
    }
}
