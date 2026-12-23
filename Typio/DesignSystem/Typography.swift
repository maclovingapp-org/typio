import AppKit
import SwiftUI

/// Typio's type scale: the system font in four sizes only, 11 pt (`.subheadline`),
/// 13 pt (`.body`, `.headline`), 15 pt (`.title3`) and 22 pt (`.title`). Hierarchy
/// comes from size and weight; shortcuts use the monospaced system face so they
/// read as input.
enum Typography {
    static let editorTitle = Font.title.weight(.semibold)
    static let rowTitle = Font.body.weight(.medium)
    static let rowPreview = Font.subheadline
    static let rowShortcut = Font.system(.subheadline, design: .monospaced)
    static let fieldShortcut = Font.system(.body, design: .monospaced)
    static let fieldLabel = Font.body
    static let message = Font.subheadline
    static let placeholderTitle = Font.title3
    static let rowStat = Font.body.weight(.semibold)
    static let statsHero = Font.title.weight(.bold)
    static let statsTile = Font.title3.weight(.semibold)
    static let statsSection = Font.headline

    /// The snippet content editor is AppKit-backed, so it needs `NSFont`s.
    enum Editor {
        static let pointSize: CGFloat = 13
        static let lineHeightMultiple: CGFloat = 1.22
        static var body: NSFont { .systemFont(ofSize: pointSize) }
        static var token: NSFont { .monospacedSystemFont(ofSize: pointSize, weight: .medium) }
    }
}
