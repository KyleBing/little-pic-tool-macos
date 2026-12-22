import Foundation
import AppKit
import SwiftUI
import Observation
import UniformTypeIdentifiers

@MainActor
@Observable
final class ImageSortStore {
    var items: [ImageItem] = [] {
        didSet {
            itemMap = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            rebuildDisplayedItems()
        }
    }
    /// Order of images not assigned to any staging group.
    var ungroupedIDs: [UUID] = [] {
        didSet { rebuildDisplayedItems() }
    }
    var groups: [StagingGroup] = [] {
        didSet { rebuildDisplayedItems() }
    }
    /// `nil` means the ungrouped pool is active.
    var activeGroupID: UUID? {
        didSet { rebuildDisplayedItems() }
    }
    var selectedIDs: Set<UUID> = []
    var focusedID: UUID?
    var folderURL: URL?
    var recentFolders: [URL] = []
    var viewMode: ViewMode = .list
    var fileSortKey: FileSortKey {
        didSet { UserDefaults.standard.set(fileSortKey.rawValue, forKey: "fileSortKey") }
    }
    var fileSortAscending: Bool {
        didSet { UserDefaults.standard.set(fileSortAscending, forKey: "fileSortAscending") }
    }
    /// Naming for the ungrouped pool.
    var renamePattern: RenamePattern = .padded
    var namePrefix: String = "img_"
    var nameSuffix: String = ""
    var usePrefix: Bool = true
    var useSuffix: Bool = false
    var startIndex: Int = 1
    var padWidth: Int = 3
    var findText: String = ""
    var replaceText: String = ""
    var useRegex: Bool = false
    var thumbnailAspect: ThumbnailAspect {
        didSet { UserDefaults.standard.set(thumbnailAspect.rawValue, forKey: "thumbnailAspect") }
    }
    var thumbnailFitMode: ThumbnailFitMode {
        didSet { UserDefaults.standard.set(thumbnailFitMode.rawValue, forKey: "thumbnailFitMode") }
    }
    var thumbnailColumnsPerRow: Int {
        didSet { UserDefaults.standard.set(thumbnailColumnsPerRow, forKey: "thumbnailColumnsPerRow") }
    }
    /// Slideshow advance interval in seconds (persisted).
    var slideshowInterval: Double {
        didSet { UserDefaults.standard.set(slideshowInterval, forKey: "slideshowInterval") }
    }
    var appMode: AppMode {
        didSet {
            UserDefaults.standard.set(appMode.rawValue, forKey: "appMode")
            let sort = appMode == .sort
            if isSortMode != sort {
                isSortMode = sort
            }
        }
    }
    var convertFormat: ConvertOutputFormat {
        didSet { UserDefaults.standard.set(convertFormat.rawValue, forKey: "convertFormat") }
    }
    var convertQuality: Double {
        didSet { UserDefaults.standard.set(convertQuality, forKey: "convertQuality") }
    }
    var convertResizeMode: ConvertResizeMode {
        didSet { UserDefaults.standard.set(convertResizeMode.rawValue, forKey: "convertResizeMode") }
    }
    var convertResizePercent: Int {
        didSet { UserDefaults.standard.set(convertResizePercent, forKey: "convertResizePercent") }
    }
    var convertMaxWidth: Int {
        didSet { UserDefaults.standard.set(convertMaxWidth, forKey: "convertMaxWidth") }
    }
    var convertMaxHeight: Int {
        didSet { UserDefaults.standard.set(convertMaxHeight, forKey: "convertMaxHeight") }
    }
    var convertCropTop: Int {
        didSet { UserDefaults.standard.set(convertCropTop, forKey: "convertCropTop") }
    }
    var convertCropRight: Int {
        didSet { UserDefaults.standard.set(convertCropRight, forKey: "convertCropRight") }
    }
    var convertCropBottom: Int {
        didSet { UserDefaults.standard.set(convertCropBottom, forKey: "convertCropBottom") }
    }
    var convertCropLeft: Int {
        didSet { UserDefaults.standard.set(convertCropLeft, forKey: "convertCropLeft") }
    }
    var convertCropPerSide: Bool {
        didSet { UserDefaults.standard.set(convertCropPerSide, forKey: "convertCropPerSide") }
    }
    var edgeCropOutputMode: EdgeCropOutputMode {
        didSet { UserDefaults.standard.set(edgeCropOutputMode.rawValue, forKey: "edgeCropOutputMode") }
    }
    var convertDestination: ConvertOutputDestination {
        didSet { UserDefaults.standard.set(convertDestination.rawValue, forKey: "convertDestination") }
    }
    var convertCustomFolderURL: URL?
    var isConverting: Bool = false
    var convertProgress: (done: Int, total: Int) = (0, 0)
    var isDirty: Bool = false
    var lastMessage: String?
    var showRenameConfirm: Bool = false
    var showConvertConfirm: Bool = false
    var showConvertResult: Bool = false
    var lastConvertResult: ConvertJobResult?
    var lastJobKind: BatchJobKind = .convert
    var lastJobReplacedOriginals: Bool = false
    var showDeleteConvertedSourcesConfirm: Bool = false
    var showCropConfirm: Bool = false
    var pendingConvertScope: ConvertScope = .selection
    var pendingConvertSourceBytes: Int64 = 0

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
    enum RenameScope: Equatable {
        case all
        case selection
        case group(UUID)
    }

    var pendingPlan: [RenamePlanItem] = []
    private(set) var pendingRenameScope: RenameScope = .all
    private(set) var pendingRenameGroupName: String?
    private(set) var pendingRenameGroupLabels: [UUID: String] = [:]
    private(set) var pendingRenameTotalCount: Int = 0
    private(set) var plannedNames: [UUID: String] = [:]
    private(set) var projectFileExists: Bool = false
    /// Inline single-file rename (basename only, extension kept).
    var inlineRenameID: UUID?
    var inlineRenameText: String = ""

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
        let initialMode: AppMode
        if let raw = defaults.string(forKey: "appMode"),
           let mode = AppMode(rawValue: raw) {
            initialMode = mode
        } else {
            initialMode = .sort
        }
        appMode = initialMode
        isSortMode = initialMode == .sort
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
        if let raw = defaults.string(forKey: "edgeCropOutputMode"),
           let mode = EdgeCropOutputMode(rawValue: raw) {
            edgeCropOutputMode = mode
        } else {
            edgeCropOutputMode = .replaceOriginal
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

    private(set) var isSortMode: Bool = true
    private(set) var canUndoDelete: Bool = false
    @ObservationIgnored weak var undoManager: UndoManager?
    @ObservationIgnored private var deleteUndoStack: [DeletedBatch] = []
    private static let maxDeleteUndoCount = 50
    private(set) var itemMap: [UUID: ImageItem] = [:]
    /// Items currently shown / sortable (active group or ungrouped). Cached to avoid
    /// rebuilding on unrelated `@Published` updates (e.g. `appMode`, `selectedIDs`, `viewMode`).
    private(set) var displayedItems: [ImageItem] = []

    private func rebuildDisplayedItems() {
        if let group = activeGroup {
            displayedItems = group.itemIDs.compactMap { itemMap[$0] }
        } else {
            displayedItems = ungroupedIDs.compactMap { itemMap[$0] }
        }
    }

    var activeGroup: StagingGroup? {
        guard let activeGroupID else { return nil }
        return groups.first { $0.id == activeGroupID }
    }

    var activeGroupIndex: Int? {
        guard let activeGroupID else { return nil }
        return groups.firstIndex { $0.id == activeGroupID }
    }

    var canExecute: Bool {
        !items.isEmpty && isDirty
    }

    var ungroupedRenameRule: RenameRule {
        RenameRule(
            pattern: renamePattern,
            prefix: namePrefix,
            suffix: nameSuffix,
            usePrefix: usePrefix,
            useSuffix: useSuffix,
            startIndex: startIndex,
            padWidth: padWidth,
            findText: findText,
            replaceText: replaceText,
            useRegex: useRegex
        )
    }

    var activeRenameRule: RenameRule {
        activeGroup?.renameRule ?? ungroupedRenameRule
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
                rule: group.renameRule
            )
        }
        let ungrouped = ungroupedIDs.compactMap { map[$0] }
        plan += RenameService.buildPlan(
            items: ungrouped,
            rule: ungroupedRenameRule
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
            noteNamingChanged()
        }
    }

    var activeNameSuffix: String {
        get { activeGroup?.nameSuffix ?? nameSuffix }
        set {
            if let idx = activeGroupIndex {
                var group = groups[idx]
                group.nameSuffix = newValue
                groups[idx] = group
            } else {
                nameSuffix = newValue
            }
            noteNamingChanged()
        }
    }

    var activeUsePrefix: Bool {
        get { activeGroup?.usePrefix ?? usePrefix }
        set {
            if let idx = activeGroupIndex {
                var group = groups[idx]
                group.usePrefix = newValue
                groups[idx] = group
            } else {
                usePrefix = newValue
            }
            noteNamingChanged()
        }
    }

    var activeUseSuffix: Bool {
        get { activeGroup?.useSuffix ?? useSuffix }
        set {
            if let idx = activeGroupIndex {
                var group = groups[idx]
                group.useSuffix = newValue
                groups[idx] = group
            } else {
                useSuffix = newValue
            }
            noteNamingChanged()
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
            noteNamingChanged()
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
            noteNamingChanged()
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
            noteNamingChanged()
        }
    }

    var activeFindText: String {
        get { activeGroup?.findText ?? findText }
        set {
            if let idx = activeGroupIndex {
                var group = groups[idx]
                group.findText = newValue
                groups[idx] = group
            } else {
                findText = newValue
            }
            noteNamingChanged()
        }
    }

    var activeReplaceText: String {
        get { activeGroup?.replaceText ?? replaceText }
        set {
            if let idx = activeGroupIndex {
                var group = groups[idx]
                group.replaceText = newValue
                groups[idx] = group
            } else {
                replaceText = newValue
            }
            noteNamingChanged()
        }
    }

    var activeUseRegex: Bool {
        get { activeGroup?.useRegex ?? useRegex }
        set {
            if let idx = activeGroupIndex {
                var group = groups[idx]
                group.useRegex = newValue
                groups[idx] = group
            } else {
                useRegex = newValue
            }
            noteNamingChanged()
        }
    }

    var activeRegexError: String? {
        guard activeUseRegex else { return nil }
        return RenameService.regexError(in: activeFindText)
    }

    /// Live from → to preview for the focused image, or the first image in the current pool.
    var activeRenamePreview: (from: String, to: String)? {
        let pool = displayedItems
        guard !pool.isEmpty else { return nil }
        let item: ImageItem
        if let focusedID, let focused = pool.first(where: { $0.id == focusedID }) {
            item = focused
        } else if let first = pool.first {
            item = first
        } else {
            return nil
        }
        let toName = plannedNames[item.id] ?? item.displayName
        return (item.displayName, toName)
    }

    func noteNamingChanged() {
        if !items.isEmpty {
            isDirty = true
        }
        refreshPlannedNames()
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
            clearDeleteHistory()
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
            ThumbnailCache.shared.prewarm(urls: loaded.map(\.url), maxPixelSize: 320)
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
            clearDeleteHistory()
            items = loaded
            initialOrderIDs = loaded.map(\.id)
            applyFilenameSnapshot(snapshot, nameMap: [:])
            projectFileExists = GroupPersistence.exists(in: folder)
            selectedIDs = []
            focusedID = displayedItems.first?.id
            anchorID = nil
            markDirty()
            ThumbnailCache.shared.prewarm(urls: loaded.map(\.url), maxPixelSize: 320)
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

        func namingSettings(_ rule: RenameRule) -> GroupPersistence.NamingSettings {
            GroupPersistence.NamingSettings(
                namePrefix: rule.prefix,
                nameSuffix: rule.suffix,
                usePrefix: rule.usePrefix,
                useSuffix: rule.useSuffix,
                renamePattern: rule.pattern.rawValue,
                startIndex: rule.startIndex,
                padWidth: rule.padWidth,
                findText: rule.findText,
                replaceText: rule.replaceText,
                useRegex: rule.useRegex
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
                    naming: namingSettings(group.renameRule)
                )
            )
        }
        stages.append(
            stage(
                id: nil,
                name: "未分组",
                kind: "ungrouped",
                itemIDs: ungroupedIDs,
                naming: namingSettings(ungroupedRenameRule)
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
                naming: namingSettings(group.renameRule)
            )
        }

        return GroupPersistence.ProjectFile(
            version: 3,
            savedAt: Date(),
            description: "PicSort 完整操作计划：分组顺序、组内排序、命名规则，以及执行重命名时的 from→to 步骤。",
            stages: stages,
            renamePlan: renameSteps,
            totalFiles: renameSteps.count,
            changingFiles: renameSteps.filter(\.willChange).count,
            ungroupedFileNames: ungroupedIDs.compactMap(fileName),
            ungroupedNaming: namingSettings(ungroupedRenameRule),
            groups: savedGroups
        )
    }

    private func namingSettings(from rule: RenameRule) -> GroupPersistence.NamingSettings {
        GroupPersistence.NamingSettings(
            namePrefix: rule.prefix,
            nameSuffix: rule.suffix,
            usePrefix: rule.usePrefix,
            useSuffix: rule.useSuffix,
            renamePattern: rule.pattern.rawValue,
            startIndex: rule.startIndex,
            padWidth: rule.padWidth,
            findText: rule.findText,
            replaceText: rule.replaceText,
            useRegex: rule.useRegex
        )
    }

    private func applyUngroupedNaming(_ naming: GroupPersistence.NamingSettings) {
        namePrefix = naming.namePrefix
        nameSuffix = naming.nameSuffix
        usePrefix = naming.usePrefix
        useSuffix = naming.useSuffix
        renamePattern = RenamePattern(rawValue: naming.renamePattern) ?? .padded
        startIndex = naming.startIndex
        padWidth = naming.padWidth
        findText = naming.findText
        replaceText = naming.replaceText
        useRegex = naming.useRegex
    }

    private func stagingGroup(
        from saved: GroupPersistence.SavedGroup,
        itemIDs: [UUID]
    ) -> StagingGroup {
        stagingGroup(
            id: saved.id,
            name: saved.name,
            itemIDs: itemIDs,
            naming: saved.naming,
            prefixOverride: nil
        )
    }

    private func stagingGroup(
        id: UUID,
        name: String,
        itemIDs: [UUID],
        naming: GroupPersistence.NamingSettings,
        prefixOverride: String?
    ) -> StagingGroup {
        StagingGroup(
            id: id,
            name: name,
            itemIDs: itemIDs,
            namePrefix: prefixOverride ?? naming.namePrefix,
            nameSuffix: naming.nameSuffix,
            usePrefix: naming.usePrefix,
            useSuffix: naming.useSuffix,
            renamePattern: RenamePattern(rawValue: naming.renamePattern) ?? .padded,
            startIndex: naming.startIndex,
            padWidth: naming.padWidth,
            findText: naming.findText,
            replaceText: naming.replaceText,
            useRegex: naming.useRegex
        )
    }

    private func applyProjectFile(_ project: GroupPersistence.ProjectFile) {
        let normalized = GroupPersistence.normalizedGroups(from: project)
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.displayName, $0) })
        let resolve: ([String]) -> [UUID] = { names in
            names.compactMap { byName[$0]?.id }
        }

        applyUngroupedNaming(normalized.ungroupedNaming)

        groups = normalized.groups.map { saved in
            stagingGroup(from: saved, itemIDs: resolve(saved.fileNames))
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
                    namingSettings(from: $0.renameRule)
                )
            },
            ungroupedNaming: namingSettings(from: ungroupedRenameRule)
        )
    }

    /// Rematch groups after reload. `nameMap` maps old filename → new filename (identity if absent).
    private func applyFilenameSnapshot(
        _ snapshot: FilenameSnapshot,
        nameMap: [String: String],
        resetGroupPrefixesFor resetGroupIDs: Set<UUID> = []
    ) {
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.displayName, $0) })
        let resolve: ([String]) -> [UUID] = { names in
            names.compactMap { old in
                let current = nameMap[old] ?? old
                return byName[current]?.id
            }
        }

        applyUngroupedNaming(snapshot.ungroupedNaming)

        groups = snapshot.groups.map { saved in
            let prefix = resetGroupIDs.contains(saved.id)
                ? Self.defaultPrefix(forGroupName: saved.name)
                : saved.naming.namePrefix
            return stagingGroup(
                id: saved.id,
                name: saved.name,
                itemIDs: resolve(saved.names),
                naming: saved.naming,
                prefixOverride: prefix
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
            nameSuffix: nameSuffix,
            usePrefix: true,
            useSuffix: useSuffix,
            renamePattern: renamePattern,
            startIndex: startIndex,
            padWidth: padWidth,
            findText: findText,
            replaceText: replaceText,
            useRegex: useRegex
        )
        groups.append(group)
        activeGroupID = group.id
        markDirty()
        lastMessage = "已创建「\(group.name)」"
        return group
    }

    @discardableResult
    func createGroupWithSelection() -> StagingGroup {
        let ordered = displayedItems.map(\.id).filter { selectedIDs.contains($0) }
        let group = createGroup()
        if !ordered.isEmpty {
            addIDs(ordered, toGroup: group.id)
        }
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

    private struct DeletedEntry {
        let item: ImageItem
        let trashedURL: URL?
        let itemsIndex: Int
        let ungroupedIndex: Int?
        let groupLocation: (groupID: UUID, index: Int)?
        let initialOrderIndex: Int?
    }

    private struct DeletedBatch {
        let id = UUID()
        let entries: [DeletedEntry]
        let previousFocusedID: UUID?
        let previousActiveGroupID: UUID?
    }

    var canDeleteSelection: Bool {
        !selectedIDs.isEmpty && inlineRenameID == nil
    }

    /// Moves selected files directly to Trash without confirmation, supporting undo.
    func deleteSelection() {
        let ids = Array(selectedIDs)
        guard !ids.isEmpty, inlineRenameID == nil else { return }
        deleteItems(ids: ids)
    }

    private func deleteItems(ids: [UUID]) {
        let idSet = Set(ids)
        guard !idSet.isEmpty else { return }

        let oldDisplayed = displayedItems
        let oldFocusedID = focusedID
        let oldActiveGroupID = activeGroupID

        // Capture next focus candidate before mutating pools.
        let nextFocusID: UUID? = {
            if let oldFocusedID, idSet.contains(oldFocusedID),
               let idx = oldDisplayed.firstIndex(where: { $0.id == oldFocusedID }) {
                if let after = oldDisplayed[(idx + 1)...].first(where: { !idSet.contains($0.id) }) {
                    return after.id
                }
                if let before = oldDisplayed[..<idx].last(where: { !idSet.contains($0.id) }) {
                    return before.id
                }
                return nil
            }
            return oldFocusedID
        }()

        // Pre-index current positions so undo restores exact order across pools.
        var itemsIndexByID: [UUID: Int] = [:]
        itemsIndexByID.reserveCapacity(items.count)
        for (idx, item) in items.enumerated() { itemsIndexByID[item.id] = idx }

        var ungroupedIndexByID: [UUID: Int] = [:]
        for (idx, id) in ungroupedIDs.enumerated() where idSet.contains(id) {
            ungroupedIndexByID[id] = idx
        }

        var groupLocationByID: [UUID: (groupID: UUID, index: Int)] = [:]
        for group in groups {
            for (idx, id) in group.itemIDs.enumerated() where idSet.contains(id) {
                groupLocationByID[id] = (group.id, idx)
            }
        }

        var initialIndexByID: [UUID: Int] = [:]
        for (idx, id) in initialOrderIDs.enumerated() where idSet.contains(id) {
            initialIndexByID[id] = idx
        }

        let map = itemMap
        let targets = idSet.compactMap { map[$0] }
        guard !targets.isEmpty else { return }

        var successIDs = Set<UUID>()
        var deletedEntries: [DeletedEntry] = []
        var failCount = 0
        for item in targets {
            do {
                var resulting: NSURL?
                try FileManager.default.trashItem(at: item.url, resultingItemURL: &resulting)
                successIDs.insert(item.id)
                deletedEntries.append(
                    DeletedEntry(
                        item: item,
                        trashedURL: resulting as URL?,
                        itemsIndex: itemsIndexByID[item.id] ?? items.count,
                        ungroupedIndex: ungroupedIndexByID[item.id],
                        groupLocation: groupLocationByID[item.id],
                        initialOrderIndex: initialIndexByID[item.id]
                    )
                )
            } catch {
                failCount += 1
            }
        }

        guard !successIDs.isEmpty else {
            lastMessage = "移到废纸篓失败（\(failCount) 个）"
            return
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
        if let oldFocusedID, successIDs.contains(oldFocusedID) {
            let resolved = nextFocusID.flatMap { id in displayedItems.contains(where: { $0.id == id }) ? id : nil }
                ?? displayedItems.first?.id
            focusedID = resolved
            if let resolved, selectedIDs.isEmpty {
                selectedIDs = [resolved]
                anchorID = resolved
            }
        }

        let batch = DeletedBatch(
            entries: deletedEntries,
            previousFocusedID: oldFocusedID,
            previousActiveGroupID: oldActiveGroupID
        )
        deleteUndoStack.append(batch)
        if deleteUndoStack.count > Self.maxDeleteUndoCount {
            deleteUndoStack.removeFirst(deleteUndoStack.count - Self.maxDeleteUndoCount)
        }
        updateCanUndoDelete()

        let batchID = batch.id
        let manager = undoManager ?? NSApp.keyWindow?.undoManager
        manager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.undoDelete(batchID: batchID)
            }
        }
        manager?.setActionName("移到废纸篓")

        markDirty()

        if failCount == 0 {
            lastMessage = "已将 \(successIDs.count) 个文件移到废纸篓"
        } else {
            lastMessage = "已删除 \(successIDs.count) 个，失败 \(failCount) 个"
        }
    }

    func undoLastDelete() {
        guard let last = deleteUndoStack.last else { return }
        undoDelete(batchID: last.id)
        if deleteUndoStack.isEmpty {
            undoManager?.removeAllActions(withTarget: self)
            if let keyUM = NSApp.keyWindow?.undoManager, keyUM !== undoManager {
                keyUM.removeAllActions(withTarget: self)
            }
        }
    }

    private func undoDelete(batchID: UUID) {
        guard let stackIndex = deleteUndoStack.firstIndex(where: { $0.id == batchID }) else { return }
        let batch = deleteUndoStack.remove(at: stackIndex)
        updateCanUndoDelete()

        let fm = FileManager.default
        var restored: [DeletedEntry] = []
        var failCount = 0

        for entry in batch.entries {
            guard let trashedURL = entry.trashedURL,
                  fm.fileExists(atPath: trashedURL.path),
                  !fm.fileExists(atPath: entry.item.url.path) else {
                failCount += 1
                continue
            }
            do {
                try fm.moveItem(at: trashedURL, to: entry.item.url)
                restored.append(entry)
            } catch {
                failCount += 1
            }
        }

        guard !restored.isEmpty else {
            lastMessage = "撤销失败：废纸篓中的文件已不存在或原位置已有同名文件"
            return
        }

        var updatedItems = items
        for entry in restored.sorted(by: { $0.itemsIndex < $1.itemsIndex }) {
            let idx = min(max(entry.itemsIndex, 0), updatedItems.count)
            updatedItems.insert(entry.item, at: idx)
        }
        items = updatedItems

        var updatedInitial = initialOrderIDs
        for entry in restored.compactMap({ e in e.initialOrderIndex.map { (e, $0) } }).sorted(by: { $0.1 < $1.1 }) {
            let idx = min(max(entry.1, 0), updatedInitial.count)
            updatedInitial.insert(entry.0.item.id, at: idx)
        }
        initialOrderIDs = updatedInitial

        var updatedUngrouped = ungroupedIDs
        for entry in restored.compactMap({ e in e.ungroupedIndex.map { (e, $0) } }).sorted(by: { $0.1 < $1.1 }) {
            let idx = min(max(entry.1, 0), updatedUngrouped.count)
            updatedUngrouped.insert(entry.0.item.id, at: idx)
        }

        var updatedGroups = groups
        var fallbackToUngrouped: [UUID] = []
        let groupEntries = restored.compactMap { e in e.groupLocation.map { (e, $0.groupID, $0.index) } }
            .sorted(by: { $0.2 < $1.2 })
        for (entry, groupID, savedIdx) in groupEntries {
            if let gIdx = updatedGroups.firstIndex(where: { $0.id == groupID }) {
                let idx = min(max(savedIdx, 0), updatedGroups[gIdx].itemIDs.count)
                updatedGroups[gIdx].itemIDs.insert(entry.item.id, at: idx)
            } else {
                fallbackToUngrouped.append(entry.item.id)
            }
        }
        updatedUngrouped.append(contentsOf: fallbackToUngrouped)
        ungroupedIDs = updatedUngrouped
        groups = updatedGroups

        if let prevGroupID = batch.previousActiveGroupID {
            if groups.contains(where: { $0.id == prevGroupID }) {
                activeGroupID = prevGroupID
            } else {
                activeGroupID = nil
            }
        } else {
            activeGroupID = nil
        }

        let restoredIDs = restored.map { $0.item.id }
        let restoredSet = Set(restoredIDs)
        selectedIDs = restoredSet
        if let prevFocused = batch.previousFocusedID, restoredSet.contains(prevFocused) {
            focusedID = prevFocused
        } else {
            focusedID = restoredIDs.first
        }
        anchorID = focusedID

        let manager = undoManager ?? NSApp.keyWindow?.undoManager
        if let manager, manager.isUndoing {
            manager.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    target.deleteItems(ids: restoredIDs)
                }
            }
            manager.setActionName("移到废纸篓")
        }

        markDirty()
        if failCount == 0 {
            lastMessage = "已撤销，恢复 \(restored.count) 个文件"
        } else {
            lastMessage = "已恢复 \(restored.count) 个文件，\(failCount) 个无法恢复"
        }
    }

    private func updateCanUndoDelete() {
        let value = !deleteUndoStack.isEmpty
        if canUndoDelete != value {
            canUndoDelete = value
        }
    }

    private func clearDeleteHistory() {
        deleteUndoStack.removeAll()
        updateCanUndoDelete()
        undoManager?.removeAllActions(withTarget: self)
        if let keyUM = NSApp.keyWindow?.undoManager, keyUM !== undoManager {
            keyUM.removeAllActions(withTarget: self)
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
                lastJobReplacedOriginals = false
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

    /// Crop a single image directly from the preview without resetting folder selection or groups.
    func cropSingleImage(
        _ item: ImageItem,
        normalizedRect: CGRect,
        outputMode: EdgeCropOutputMode
    ) async throws -> ImageConvertService.SingleCropResult {
        let result = try await Task.detached(priority: .userInitiated) {
            try ImageConvertService.cropSingleImage(
                item: item,
                normalizedRect: normalizedRect,
                outputMode: outputMode
            )
        }.value

        let destURL = result.record.destinationURL
        let values = try? destURL.resourceValues(forKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey])
        let newSize = values?.fileSize.map(Int64.init) ?? result.record.afterBytes
        let newModDate = values?.contentModificationDate ?? Date()

        switch outputMode {
        case .replaceOriginal:
            ThumbnailCache.shared.invalidate(url: item.url)
            if destURL.standardizedFileURL != item.url.standardizedFileURL {
                ThumbnailCache.shared.invalidate(url: destURL)
            }
            if let idx = items.firstIndex(where: { $0.id == item.id }) {
                items[idx] = item.withFileURL(
                    destURL,
                    fileSize: newSize,
                    modificationDate: newModDate,
                    contentRevision: item.contentRevision + 1
                )
                refreshPlannedNames()
            }
            if result.convertedToPNGFallback {
                lastMessage = "已裁切并保存为 \(destURL.lastPathComponent)（原格式不支持直接写入，原图已移到废纸篓）"
            } else {
                lastMessage = "已裁切 \(destURL.lastPathComponent)（\(result.outputWidth)×\(result.outputHeight)）"
            }

        case .createNew:
            ThumbnailCache.shared.invalidate(url: destURL)
            let newItem = ImageItem(
                url: destURL,
                fileSize: newSize,
                creationDate: values?.creationDate ?? Date(),
                modificationDate: newModDate
            )
            if let idx = items.firstIndex(where: { $0.id == item.id }) {
                items.insert(newItem, at: idx + 1)
            } else {
                items.append(newItem)
            }
            if let initIdx = initialOrderIDs.firstIndex(of: item.id) {
                initialOrderIDs.insert(newItem.id, at: initIdx + 1)
            } else {
                initialOrderIDs.append(newItem.id)
            }
            if let gIdx = groups.firstIndex(where: { $0.itemIDs.contains(item.id) }) {
                var group = groups[gIdx]
                if let pos = group.itemIDs.firstIndex(of: item.id) {
                    group.itemIDs.insert(newItem.id, at: pos + 1)
                } else {
                    group.itemIDs.append(newItem.id)
                }
                groups[gIdx] = group
            } else if let pos = ungroupedIDs.firstIndex(of: item.id) {
                ungroupedIDs.insert(newItem.id, at: pos + 1)
            } else {
                ungroupedIDs.append(newItem.id)
            }
            selectSingle(newItem.id)
            refreshPlannedNames()
            if result.convertedToPNGFallback {
                lastMessage = "已另存副本 \(destURL.lastPathComponent)（原格式不支持直接写入，已转为 PNG）"
            } else {
                lastMessage = "已另存副本 \(destURL.lastPathComponent)（\(result.outputWidth)×\(result.outputHeight)）"
            }
        }

        return result
    }

    func executeEdgeCrop() {
        guard let folder = folderURL else { return }
        let targets = convertTargetItems
        let insets = edgeCropInsets
        let outputMode = edgeCropOutputMode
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
                    let job = try ImageConvertService.cropEdges(
                        items: targets,
                        folderURL: folder,
                        insets: insets,
                        outputMode: outputMode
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
                lastJobReplacedOriginals = (outputMode == .replaceOriginal)
                lastConvertResult = job
                var parts: [String] = []
                if job.converted > 0 { parts.append("成功 \(job.converted)") }
                if job.failed > 0 { parts.append("失败 \(job.failed)") }
                if job.converted > 0 {
                    parts.append(ByteFormat.signedDelta(-job.savedBytes))
                }
                let prefix = outputMode == .replaceOriginal ? "裁切完成并已替换原图" : "裁切完成，已生成新文件"
                lastMessage = parts.isEmpty ? "无文件被裁切" : "\(prefix)：\(parts.joined(separator: " · "))"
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
        guard !lastJobReplacedOriginals else { return false }
        guard let result = lastConvertResult else { return false }
        return result.records.contains { $0.sourceURL != $0.destinationURL }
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

    func prepareExecute(scope: RenameScope = .all) {
        do {
            try validateRenameRules(scope: scope)
        } catch {
            lastMessage = "无法重命名：\(error.localizedDescription)"
            return
        }

        let plan: [RenamePlanItem]
        var groupLabels: [UUID: String] = [:]
        var resolvedGroupName: String?

        switch scope {
        case .all:
            let map = itemMap
            var full: [RenamePlanItem] = []
            for group in groups {
                let groupItems = group.itemIDs.compactMap { map[$0] }
                let built = RenameService.buildPlan(
                    items: groupItems,
                    rule: group.renameRule
                )
                for row in built { groupLabels[row.id] = group.name }
                full += built
            }
            let ungrouped = ungroupedIDs.compactMap { map[$0] }
            let builtUngrouped = RenameService.buildPlan(
                items: ungrouped,
                rule: ungroupedRenameRule
            )
            for row in builtUngrouped { groupLabels[row.id] = "未分组" }
            full += builtUngrouped
            plan = full

        case .selection:
            let selected = displayedItems.filter { selectedIDs.contains($0.id) }
            guard !selected.isEmpty else {
                lastMessage = "请先选择要重命名的条目"
                return
            }
            let label = activeGroup?.name ?? "未分组"
            resolvedGroupName = activeGroup?.name
            plan = RenameService.buildPlan(
                items: selected,
                rule: activeRenameRule
            )
            for row in plan { groupLabels[row.id] = label }

        case .group(let groupID):
            guard let group = groups.first(where: { $0.id == groupID }) else {
                lastMessage = "未找到指定分组"
                return
            }
            let map = itemMap
            let groupItems = group.itemIDs.compactMap { map[$0] }
            guard !groupItems.isEmpty else {
                lastMessage = "「\(group.name)」中没有可重命名的图片"
                return
            }
            resolvedGroupName = group.name
            plan = RenameService.buildPlan(
                items: groupItems,
                rule: group.renameRule
            )
            for row in plan { groupLabels[row.id] = group.name }
        }

        let changed = plan.filter { $0.fromName != $0.toName }
        guard !changed.isEmpty else {
            switch scope {
            case .all:
                lastMessage = "当前顺序与命名规则无需改动"
            case .selection:
                lastMessage = "选中条目与当前命名规则无需改动"
            case .group:
                lastMessage = "「\(resolvedGroupName ?? "该分组")」与当前命名规则无需改动"
            }
            return
        }
        do {
            try RenameService.validate(plan: changed)
        } catch {
            lastMessage = "无法重命名：\(error.localizedDescription)"
            return
        }
        pendingPlan = changed
        pendingRenameScope = scope
        pendingRenameGroupName = resolvedGroupName
        pendingRenameGroupLabels = groupLabels
        pendingRenameTotalCount = plan.count
        showRenameConfirm = true
    }

    private func validateRenameRules(scope: RenameScope) throws {
        switch scope {
        case .all:
            for group in groups where !group.itemIDs.isEmpty {
                try RenameService.validate(rule: group.renameRule)
            }
            if !ungroupedIDs.isEmpty {
                try RenameService.validate(rule: ungroupedRenameRule)
            }
        case .selection:
            try RenameService.validate(rule: activeRenameRule)
        case .group(let groupID):
            if let group = groups.first(where: { $0.id == groupID }) {
                try RenameService.validate(rule: group.renameRule)
            }
        }
    }

    func cancelPendingRename() {
        pendingPlan = []
        pendingRenameScope = .all
        pendingRenameGroupName = nil
        pendingRenameGroupLabels = [:]
        pendingRenameTotalCount = 0
        showRenameConfirm = false
    }

    func executeRename() {
        guard let folder = folderURL else { return }
        let scope: RenameScope = pendingPlan.isEmpty ? .all : pendingRenameScope
        let groupName = pendingRenameGroupName
        let plan = pendingPlan.isEmpty ? buildFullPlan() : pendingPlan
        let snapshot = makeFilenameSnapshot()
        let nameMap = Dictionary(uniqueKeysWithValues: plan.map { ($0.fromName, $0.toName) })
        let changedCount = plan.filter { $0.fromName != $0.toName }.count

        let resetIDs: Set<UUID>
        switch scope {
        case .all:
            resetIDs = Set(groups.map(\.id))
        case .group(let id):
            resetIDs = [id]
        case .selection:
            resetIDs = []
        }

        do {
            try RenameService.execute(plan: plan)
            ThumbnailCache.shared.clear()
            clearDeleteHistory()
            let loaded = try ImageLoader.loadImages(from: folder)
            items = loaded
            initialOrderIDs = loaded.map(\.id)
            applyFilenameSnapshot(snapshot, nameMap: nameMap, resetGroupPrefixesFor: resetIDs)
            switch scope {
            case .selection:
                let renamedNames = Set(plan.map(\.toName))
                let restoredIDs = displayedItems.filter { renamedNames.contains($0.displayName) }.map(\.id)
                selectedIDs = Set(restoredIDs)
                focusedID = restoredIDs.first ?? displayedItems.first?.id
                anchorID = focusedID
            case .group, .all:
                selectedIDs = []
                focusedID = displayedItems.first?.id
                anchorID = nil
                if scope == .all {
                    isDirty = false
                }
            }
            refreshPlannedNames()
            if projectFileExists || !groups.isEmpty || scope == .all {
                try GroupPersistence.save(makeProjectFile(), to: folder)
                projectFileExists = true
            }
            ThumbnailCache.shared.prewarm(urls: loaded.map(\.url), maxPixelSize: 320)
            switch scope {
            case .all:
                lastMessage = "已重命名 \(changedCount) 个文件，分组已按新文件名回填并保存"
            case .selection:
                lastMessage = "已重命名 \(changedCount) 个选中文件"
            case .group:
                lastMessage = "已重命名「\(groupName ?? "分组")」中的 \(changedCount) 个文件"
            }
            cancelPendingRename()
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
