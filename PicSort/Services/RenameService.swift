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
    case invalidRegex(String)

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
        case .invalidRegex(let message):
            return "正则无效：\(message)"
        }
    }
}

enum RenameService {
    /// Placeholder for the original basename (no extension). Used when regex is off.
    static let namePlaceholder = "{name}"
    static let namePlaceholderCN = "{原文件名}"

    static func validate(rule: RenameRule) throws {
        guard rule.useRegex else { return }
        if let message = regexError(in: rule.findText) {
            throw RenameError.invalidRegex(message)
        }
    }

    static func regexError(in pattern: String) -> String? {
        guard !pattern.isEmpty else { return nil }
        do {
            _ = try NSRegularExpression(pattern: pattern)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// NSRegularExpression templates use `$1`. Also accept `${1}` and `$&`.
    static func normalizedRegexTemplate(_ template: String) -> String {
        var result = template.replacingOccurrences(of: "$&", with: "$0")
        guard let regex = try? NSRegularExpression(pattern: #"\$\{(\d+)\}"#) else {
            return result
        }
        let range = NSRange(result.startIndex..., in: result)
        result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "$$1")
        return result
    }

    static func buildPlan(
        items: [ImageItem],
        rule: RenameRule
    ) -> [RenamePlanItem] {
        let compiled = compiledRegex(for: rule)
        return items.enumerated().map { offset, item in
            let newBase = makeBaseName(
                original: item.baseName,
                offset: offset,
                rule: rule,
                regex: compiled
            )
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

    // MARK: - Name building

    private static func compiledRegex(for rule: RenameRule) -> NSRegularExpression? {
        guard rule.useRegex else { return nil }
        guard !rule.findText.isEmpty else { return nil }
        return try? NSRegularExpression(pattern: rule.findText)
    }

    private static func makeBaseName(
        original: String,
        offset: Int,
        rule: RenameRule,
        regex: NSRegularExpression?
    ) -> String {
        let replaced = applyReplace(original, rule: rule, regex: regex)
        // Prefix / suffix placeholders follow the basename after optional replace.
        let prefix = rule.usePrefix ? expandNamePlaceholders(rule.prefix, original: replaced) : ""
        let suffix = rule.useSuffix ? expandNamePlaceholders(rule.suffix, original: replaced) : ""

        let core: String
        if !rule.findText.isEmpty {
            // Find / regex always rewrite the original basename so the list can preview live.
            core = replaced
        } else {
            switch rule.pattern {
            case .sequential:
                core = "\(rule.startIndex + offset)"
            case .padded:
                core = String(format: "%0\(max(rule.padWidth, 1))d", rule.startIndex + offset)
            case .original:
                core = replaced
            }
        }

        let assembled = prefix + core + suffix
        let trimmed = assembled.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? original : trimmed
    }

    private static func applyReplace(
        _ original: String,
        rule: RenameRule,
        regex: NSRegularExpression?
    ) -> String {
        let find = rule.findText
        guard !find.isEmpty else { return original }

        if rule.useRegex {
            guard let regex else { return original }
            let range = NSRange(original.startIndex..., in: original)
            return regex.stringByReplacingMatches(
                in: original,
                range: range,
                withTemplate: normalizedRegexTemplate(rule.replaceText)
            )
        }

        let replacement = expandNamePlaceholders(rule.replaceText, original: original)
        return original.replacingOccurrences(of: find, with: replacement)
    }

    static func expandNamePlaceholders(_ text: String, original: String) -> String {
        text
            .replacingOccurrences(of: namePlaceholder, with: original)
            .replacingOccurrences(of: namePlaceholderCN, with: original)
    }
}
