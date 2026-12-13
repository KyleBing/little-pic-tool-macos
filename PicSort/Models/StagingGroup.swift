import Foundation

struct StagingGroup: Identifiable, Equatable, Hashable {
    let id: UUID
    var name: String
    var itemIDs: [UUID]
    var namePrefix: String
    var renamePattern: RenamePattern
    var startIndex: Int
    var padWidth: Int

    init(
        id: UUID = UUID(),
        name: String,
        itemIDs: [UUID] = [],
        namePrefix: String = "img_",
        renamePattern: RenamePattern = .padded,
        startIndex: Int = 1,
        padWidth: Int = 3
    ) {
        self.id = id
        self.name = name
        self.itemIDs = itemIDs
        self.namePrefix = namePrefix
        self.renamePattern = renamePattern
        self.startIndex = startIndex
        self.padWidth = padWidth
    }
}
