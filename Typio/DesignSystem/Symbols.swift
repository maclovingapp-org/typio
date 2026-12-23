import TypioCore

/// SF Symbol names, kept together so the app uses one consistent vocabulary.
enum Symbol {
    static let allSnippets = "square.stack"
    static let favorites = "star"
    static let favoriteFilled = "star.fill"
    static let group = "folder"
    static let trash = "trash"
    static let stats = "chart.bar.xaxis"
    static let characters = "character.cursor.ibeam"
    static let expansions = "text.insert"
    static let streak = "flame"
    static let bestDay = "trophy"
    static let newSnippet = "square.and.pencil"
    static let newGroup = "plus"
    static let sort = "arrow.up.arrow.down"
    static let more = "ellipsis"
    static let conflict = "exclamationmark.triangle.fill"
    static let warning = "exclamationmark.triangle"
    static let restore = "arrow.uturn.backward"
    static let duplicate = "plus.square.on.square"
    static let copy = "doc.on.doc"
    static let enable = "checkmark.circle"
    static let disable = "pause.circle"

    static func variable(_ variable: SnippetVariable) -> String {
        switch variable {
        case .date: "calendar"
        case .time: "clock"
        case .clipboard: "doc.on.clipboard"
        case .cursor: "character.cursor.ibeam"
        }
    }
}
