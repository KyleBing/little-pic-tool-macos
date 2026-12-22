import Foundation

struct StagingGroup: Identifiable, Equatable, Hashable {
    let id: UUID
    var name: String
    var itemIDs: [UUID]
    var namePrefix: String
    var nameSuffix: String
    var usePrefix: Bool
    var useSuffix: Bool
    var renamePattern: RenamePattern
    var startIndex: Int
    var padWidth: Int
    var findText: String
    var replaceText: String
    var useRegex: Bool

    init(
        id: UUID = UUID(),
        name: String,
        itemIDs: [UUID] = [],
        namePrefix: String = "img_",
        nameSuffix: String = "",
        usePrefix: Bool = true,
        useSuffix: Bool = false,
        renamePattern: RenamePattern = .padded,
        startIndex: Int = 1,
        padWidth: Int = 3,
        findText: String = "",
        replaceText: String = "",
        useRegex: Bool = false
    ) {
        self.id = id
        self.name = name
        self.itemIDs = itemIDs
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

    var renameRule: RenameRule {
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
}
