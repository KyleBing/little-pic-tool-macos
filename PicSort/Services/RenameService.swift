import Foundation

struct RenamePlanItem: Identifiable {
    let id: UUID
    let sourceURL: URL
    let destinationURL: URL
    let fromName: String
    let toName: String
}

enum RenameError: LocalizedError {
    case duplicateDestinations([String])
    case destinationConflicts([String])

    var errorDescription: String? {
        switch self {
        case .duplicateDestinations(let names):
            let preview = names.prefix(5).joined(separator: "、")
            let suffix = names.count > 5 ? " 等 \(names.count) 个" : ""
            return "目标文件名重复：\(preview)\(suffix)"
        case .destinationConflicts(let names):
            let preview = names.prefix(5).joined(separator: "、")
            let suffix = names.count > 5 ? " 等 \(names.count) 个" : ""
            return "与未选中的现有文件重名：\(preview)\(suffix)"
        }
    }
}

enum RenameService {
    static func buildPlan(
        items: [ImageItem],
        pattern: RenamePattern,
        prefix: String,
        startIndex: Int,
        padWidth: Int
    ) -> [RenamePlanItem] {
        let trimmedPrefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.enumerated().map { offset, item in
            let number = startIndex + offset
            let numberPart: String
            switch pattern {
            case .sequential:
                numberPart = "\(number)"
            case .padded:
                numberPart = String(format: "%0\(max(padWidth, 1))d", number)
            }
            let newBase = trimmedPrefix + numberPart
            let ext = item.fileExtension.isEmpty ? "" : ".\(item.fileExtension)"
            let newName = newBase + ext
            let dest = item.url.deletingLastPathComponent().appendingPathComponent(newName)
            return RenamePlanItem(
                id: item.id,
                sourceURL: item.url,
                destinationURL: dest,
                fromName: item.displayName,
                toName: newName
            )
        }
    }

    /// Validates that destinations are unique and won't overwrite files outside the rename plan.
    static func validate(plan: [RenamePlanItem]) throws {
        let fm = FileManager.default
        let changed = plan.filter { $0.sourceURL != $0.destinationURL }
        guard !changed.isEmpty else { return }

        let normalize: (URL) -> String = { $0.standardizedFileURL.path.lowercased() }
        let sourcePaths = Set(changed.map { normalize($0.sourceURL) })

        var seenDestinations = Set<String>()
        var duplicates: [String] = []
        var conflicts: [String] = []

        for item in changed {
            let destKey = normalize(item.destinationURL)
            if !seenDestinations.insert(destKey).inserted {
                duplicates.append(item.toName)
                continue
            }
            if !sourcePaths.contains(destKey), fm.fileExists(atPath: item.destinationURL.path) {
                conflicts.append(item.toName)
            }
        }

        if !duplicates.isEmpty {
            throw RenameError.duplicateDestinations(duplicates)
        }
        if !conflicts.isEmpty {
            throw RenameError.destinationConflicts(conflicts)
        }
    }

    /// Two-phase rename to avoid collisions when swapping names in the same folder.
    static func execute(plan: [RenamePlanItem]) throws {
        let fm = FileManager.default
        let changed = plan.filter { $0.sourceURL != $0.destinationURL }
        guard !changed.isEmpty else { return }
        try validate(plan: changed)

        var temps: [(temp: URL, final: URL)] = []
        temps.reserveCapacity(changed.count)

        for item in changed {
            let tempName = ".__picsort_\(item.id.uuidString)_\(item.toName)"
            let tempURL = item.sourceURL.deletingLastPathComponent().appendingPathComponent(tempName)
            try fm.moveItem(at: item.sourceURL, to: tempURL)
            temps.append((tempURL, item.destinationURL))
        }

        for pair in temps {
            if fm.fileExists(atPath: pair.final.path) {
                try fm.removeItem(at: pair.final)
            }
            try fm.moveItem(at: pair.temp, to: pair.final)
        }
    }
}
