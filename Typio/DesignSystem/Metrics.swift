import CoreGraphics

/// Typio's spacing scale. Every padding and gap in the app comes from here,
/// so related elements line up and the rhythm stays consistent.
enum Spacing {
    static let xxSmall: CGFloat = 2
    static let xSmall: CGFloat = 4
    static let small: CGFloat = 6
    static let medium: CGFloat = 8
    static let large: CGFloat = 12
    static let xLarge: CGFloat = 16
    static let xxLarge: CGFloat = 20
    static let xxxLarge: CGFloat = 28
}

/// Fixed dimensions for windows, columns and the editor.
enum Layout {
    enum Window {
        /// Sidebar, card margin, and the list and editor at their smallest.
        static let minWidth: CGFloat = 970
        static let minHeight: CGFloat = 520
        static let defaultWidth: CGFloat = 1120
        static let defaultHeight: CGFloat = 720
    }

    enum Sidebar {
        static let width: CGFloat = 228
        /// Rows start below the window's traffic lights: 46 pt, less the list's own 14 pt.
        static let trafficLightsInset: CGFloat = 32
        static let iconSize: CGFloat = 14
        static let iconFrameWidth: CGFloat = 18
        static let iconFrameHeight: CGFloat = 16
        static let footerBottomInset: CGFloat = 14
        static let footerRadius: CGFloat = 10
    }

    /// The rounded card that holds the top bar and the screen.
    enum Card {
        static let margin: CGFloat = 12
        static let radius: CGFloat = 12
        static let shadowOpacity: Double = 0.02
        static let shadowRadius: CGFloat = 5
        static let shadowY: CGFloat = 1
    }

    enum TopBar {
        static let controlHeight: CGFloat = 36
        static let inset: CGFloat = 14
        static let spacing: CGFloat = 10
        static let iconSize: CGFloat = 14
        static let searchMinWidth: CGFloat = 170
        static let searchIdealWidth: CGFloat = 260
        static let searchMaxWidth: CGFloat = 300
    }

    enum SnippetList {
        static let minWidth: CGFloat = 250
        static let idealWidth: CGFloat = 300
        static let maxWidth: CGFloat = 440
        static let rowVerticalPadding: CGFloat = Spacing.xSmall
        static let shortcutMaxWidth: CGFloat = 120
    }

    enum Editor {
        static let minWidth: CGFloat = 470
        /// Leading and trailing margin shared by the header and the text, so they align.
        static let horizontalInset: CGFloat = Spacing.xxxLarge
        static let topInset: CGFloat = Spacing.xxLarge
        static let fieldMaxWidth: CGFloat = 320
        static let contentVerticalInset: CGFloat = Spacing.xLarge
        /// Space reserved below the text for the floating variable bar.
        static let accessoryBarClearance: CGFloat = 56
    }

    enum Stats {
        static let contentMaxWidth: CGFloat = 720
        static let tileCornerRadius: CGFloat = 12
        static let tileIconHeight: CGFloat = 18
        static let chartHeight: CGFloat = 180
        static let shareBarHeight: CGFloat = 4
        static let useCountWidth: CGFloat = 64
    }
}
