import Foundation

enum GroupPersistence {
    static let fileName = ".picsort.json"

    /// Complete planned workflow for a folder: grouping, sort order, naming, and rename steps.
    struct ProjectFile: Codable {
        var version: Int
        var savedAt: Date
        /// Human-readable summary of what this file represents.
        var description: String
        /// Stages in execution order: each staging group, then ungrouped.
        var stages: [Stage]
        /// Flattened rename steps in final execution order (from → to).
        var renamePlan: [RenameStep]
        /// Convenience totals.
        var totalFiles: Int
        var changingFiles: Int

        // Legacy v1 fields (optional for decode compatibility)
        var ungroupedFileNames: [String]?
        var ungroupedNaming: NamingSettings?
        var groups: [SavedGroup]?
    }

    struct Stage: Codable, Equatable {
        var id: UUID?
        /// Display name, e.g. group name or "未分组"
        var name: String
        var kind: String // "group" | "ungrouped"
        var naming: NamingSettings
        /// Ordered source filenames in this stage
        var fileNames: [String]
        /// Planned outputs for this stage (aligned with fileNames)
        var plannedNames: [String]
    }

    struct RenameStep: Codable, Equatable {
        var index: Int
        var stageName: String
        var from: String
        var to: String
        var willChange: Bool
    }

    struct NamingSettings: Codable, Equatable {
        var namePrefix: String
        var nameSuffix: String
        var usePrefix: Bool
        var useSuffix: Bool
        var renamePattern: String
        var startIndex: Int
        var padWidth: Int
        var findText: String
        var replaceText: String
        var useRegex: Bool

        init(
            namePrefix: String,
            nameSuffix: String = "",
            usePrefix: Bool = true,
            useSuffix: Bool = false,
            renamePattern: String,
            startIndex: Int,
            padWidth: Int,
            findText: String = "",
            replaceText: String = "",
            useRegex: Bool = false
        ) {
            self.namePrefix = namePrefix
            self.nameSuffix = nameSuffix
            self.usePrefix = usePrefix
            self.useSuffix = useSuffix
            self.renamePattern = renamePattern
            self.startIndex = startIndex
            self.padWidth = padWidth
            self.findText = findText
            self.replaceText = replaceText
            self.useRegex = useRegex
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            namePrefix = try container.decode(String.self, forKey: .namePrefix)
            nameSuffix = try container.decodeIfPresent(String.self, forKey: .nameSuffix) ?? ""
            // Older files always applied prefix / suffix.
            usePrefix = try container.decodeIfPresent(Bool.self, forKey: .usePrefix) ?? true
            useSuffix = try container.decodeIfPresent(Bool.self, forKey: .useSuffix) ?? true
            renamePattern = try container.decode(String.self, forKey: .renamePattern)
            startIndex = try container.decode(Int.self, forKey: .startIndex)
            padWidth = try container.decode(Int.self, forKey: .padWidth)
            findText = try container.decodeIfPresent(String.self, forKey: .findText) ?? ""
            replaceText = try container.decodeIfPresent(String.self, forKey: .replaceText) ?? ""
            useRegex = try container.decodeIfPresent(Bool.self, forKey: .useRegex) ?? false
        }

        var renameRule: RenameRule {
            RenameRule(
                pattern: RenamePattern(rawValue: renamePattern) ?? .padded,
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
    }

    struct SavedGroup: Codable, Equatable {
        var id: UUID
        var name: String
        var fileNames: [String]
        var naming: NamingSettings
    }

    static func fileURL(in folder: URL) -> URL {
        folder.appendingPathComponent(fileName)
    }

    static func exists(in folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(in: folder).path)
    }

    static func save(_ project: ProjectFile, to folder: URL) throws {
        let url = fileURL(in: folder)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(project)
        try data.write(to: url, options: .atomic)
    }

    static func load(from folder: URL) throws -> ProjectFile {
        let url = fileURL(in: folder)
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ProjectFile.self, from: data)
    }

    /// Normalize v1 / v2 into stages + groups usable by the app.
    static func normalizedGroups(from project: ProjectFile) -> (
        groups: [SavedGroup],
        ungroupedFileNames: [String],
        ungroupedNaming: NamingSettings
    ) {
        if let stages = Optional(project.stages), !stages.isEmpty {
            var groups: [SavedGroup] = []
            var ungroupedNames: [String] = []
            var ungroupedNaming = NamingSettings(
                namePrefix: "img_",
                renamePattern: RenamePattern.padded.rawValue,
                startIndex: 1,
                padWidth: 3
            )
            for stage in stages {
                if stage.kind == "ungrouped" {
                    ungroupedNames = stage.fileNames
                    ungroupedNaming = stage.naming
                } else {
                    groups.append(
                        SavedGroup(
                            id: stage.id ?? UUID(),
                            name: stage.name,
                            fileNames: stage.fileNames,
                            naming: stage.naming
                        )
                    )
                }
            }
            return (groups, ungroupedNames, ungroupedNaming)
        }

        // v1 fallback
        return (
            project.groups ?? [],
            project.ungroupedFileNames ?? [],
            project.ungroupedNaming ?? NamingSettings(
                namePrefix: "img_",
                renamePattern: RenamePattern.padded.rawValue,
                startIndex: 1,
                padWidth: 3
            )
        )
    }
}
