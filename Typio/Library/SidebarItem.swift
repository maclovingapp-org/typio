import Foundation

/// A destination in the sidebar.
enum SidebarItem: Hashable {
    case all
    case favorites
    case group(UUID)
    case stats
    case trash

    var groupID: UUID? {
        if case .group(let id) = self { id } else { nil }
    }
}

extension SidebarItem: RawRepresentable {
    /// Compact string form used for window state restoration.
    var rawValue: String {
        switch self {
        case .all: "all"
        case .favorites: "favorites"
        case .stats: "stats"
        case .trash: "trash"
        case .group(let id): "group:\(id.uuidString)"
        }
    }

    init?(rawValue: String) {
        switch rawValue {
        case "all": self = .all
        case "favorites": self = .favorites
        case "stats": self = .stats
        case "trash": self = .trash
        default:
            guard rawValue.hasPrefix("group:"), let id = UUID(uuidString: String(rawValue.dropFirst(6))) else {
                return nil
            }
            self = .group(id)
        }
    }
}
