import Foundation
import AppKit

struct ImageItem: Identifiable, Hashable, Codable {
    let id: UUID
    let url: URL
    let originalName: String
    let fileExtension: String
    let fileSize: Int64
    let creationDate: Date?
    let modificationDate: Date?
    let contentRevision: Int

    init(
        id: UUID = UUID(),
        url: URL,
        fileSize: Int64 = 0,
        creationDate: Date? = nil,
        modificationDate: Date? = nil,
        contentRevision: Int = 0
    ) {
        self.id = id
        self.url = url
        self.originalName = url.deletingPathExtension().lastPathComponent
        self.fileExtension = url.pathExtension
        self.fileSize = fileSize
        self.creationDate = creationDate
        self.modificationDate = modificationDate
        self.contentRevision = contentRevision
    }

    var displayName: String {
        url.lastPathComponent
    }

    /// Basename without extension (for inline rename).
    var baseName: String {
        url.deletingPathExtension().lastPathComponent
    }

    func withFileURL(
        _ newURL: URL,
        fileSize: Int64? = nil,
        modificationDate: Date? = nil,
        contentRevision: Int? = nil
    ) -> ImageItem {
        ImageItem(
            id: id,
            url: newURL,
            fileSize: fileSize ?? self.fileSize,
            creationDate: creationDate,
            modificationDate: modificationDate ?? self.modificationDate,
            contentRevision: contentRevision ?? self.contentRevision
        )
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: ImageItem, rhs: ImageItem) -> Bool {
        lhs.id == rhs.id
    }
}

enum FileSortKey: String, CaseIterable, Identifiable {
    case name
    case created
    case modified
    case size
    case type

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: return "名称"
        case .created: return "创建时间"
        case .modified: return "修改时间"
        case .size: return "文件大小"
        case .type: return "文件类型"
        }
    }

    var systemImage: String {
        switch self {
        case .name: return "textformat"
        case .created: return "calendar"
        case .modified: return "clock"
        case .size: return "externaldrive"
        case .type: return "doc"
        }
    }
}

enum AppMode: String, CaseIterable, Identifiable {
    case sort
    case convert
    case edgeCrop

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sort: return "重命名"
        case .convert: return "转换"
        case .edgeCrop: return "裁切"
        }
    }

    var systemImage: String {
        switch self {
        case .sort: return "arrow.up.arrow.down"
        case .convert: return "arrow.triangle.2.circlepath"
        case .edgeCrop: return "crop"
        }
    }
}

enum ViewMode: String, CaseIterable, Identifiable {
    case list
    case thumbnail

    var id: String { rawValue }

    var title: String {
        switch self {
        case .list: return "列表"
        case .thumbnail: return "缩略图"
        }
    }

    var systemImage: String {
        switch self {
        case .list: return "list.bullet"
        case .thumbnail: return "square.grid.2x2"
        }
    }
}

enum RenamePattern: String, CaseIterable, Identifiable {
    case sequential
    case padded
    case original

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sequential: return "序号 (1, 2, 3…)"
        case .padded: return "补零序号 (001, 002…)"
        case .original: return "原文件名"
        }
    }

    var usesNumbering: Bool {
        self != .original
    }
}

/// Batch rename recipe for one pool (ungrouped or a staging group).
struct RenameRule: Equatable {
    var pattern: RenamePattern
    var prefix: String
    var suffix: String
    var usePrefix: Bool
    var useSuffix: Bool
    var startIndex: Int
    var padWidth: Int
    var findText: String
    var replaceText: String
    var useRegex: Bool

    static let `default` = RenameRule(
        pattern: .padded,
        prefix: "img_",
        suffix: "",
        usePrefix: true,
        useSuffix: false,
        startIndex: 1,
        padWidth: 3,
        findText: "",
        replaceText: "",
        useRegex: false
    )
}

enum ThumbnailAspect: String, CaseIterable, Identifiable {
    case square
    case fourThree
    case threeFour
    case sixteenNine
    case nineSixteen
    case threeTwo
    case twoThree

    var id: String { rawValue }

    var title: String {
        switch self {
        case .square: return "1:1"
        case .fourThree: return "4:3"
        case .threeFour: return "3:4"
        case .sixteenNine: return "16:9"
        case .nineSixteen: return "9:16"
        case .threeTwo: return "3:2"
        case .twoThree: return "2:3"
        }
    }

    /// width / height
    var ratio: CGFloat {
        switch self {
        case .square: return 1
        case .fourThree: return 4.0 / 3.0
        case .threeFour: return 3.0 / 4.0
        case .sixteenNine: return 16.0 / 9.0
        case .nineSixteen: return 9.0 / 16.0
        case .threeTwo: return 3.0 / 2.0
        case .twoThree: return 2.0 / 3.0
        }
    }
}

enum ThumbnailFitMode: String, CaseIterable, Identifiable {
    case crop
    case contain

    var id: String { rawValue }

    var title: String {
        switch self {
        case .crop: return "裁切填满"
        case .contain: return "完整显示"
        }
    }

    var systemImage: String {
        switch self {
        case .crop: return "rectangle.dashed.badge.record"
        case .contain: return "rectangle.inset.filled"
        }
    }
}
