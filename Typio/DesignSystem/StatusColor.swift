import AppKit
import SwiftUI

/// Status colors: the system's own. Everything else in Typio uses system
/// backgrounds, label colors and the user's accent color.
enum StatusColor {
    static let success = Color(nsColor: .systemGreen)
    static let warning = Color(nsColor: .systemOrange)
    static let critical = Color(nsColor: .systemRed)
}
