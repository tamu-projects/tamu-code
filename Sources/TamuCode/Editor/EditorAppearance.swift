import AppKit
import TamuCore

/// How the editor looks: the font size and every color it draws with. The editor takes these as values and
/// knows nothing about themes.
@MainActor
struct EditorAppearance: Equatable {
    var fontSize: Double
    var background: NSColor
    var text: NSColor
    var selection: NSColor
    var lineHighlight: NSColor
    /// The thin lines down the levels of indentation
    var indentGuide: NSColor
    /// The note after the current line (who last changed it)
    var lineNote: NSColor
    /// The mark at the end of a line with folded lines under it
    var foldMark: NSColor
    var gutterText: NSColor
    var gutterActiveText: NSColor
    var diffAdded: NSColor
    var diffModified: NSColor
    var diffDeleted: NSColor
    var bracketMatch: NSColor
    var tokens: [TokenKind: NSColor]

    var font: NSFont { .monospacedSystemFont(ofSize: fontSize, weight: .regular) }
    var gutterFont: NSFont { .monospacedDigitSystemFont(ofSize: max(fontSize - 1, 8), weight: .regular) }

    /// Changes whenever the attributes kept in a document's text storage (font, default color) have to be
    /// applied again
    var styleKey: String { "\(fontSize)-\(text.description)" }

    /// Placeholder colors, nearly all taken from the system, which follow light and dark mode by themselves. The
    /// app's own themes replace this once the design is settled.
    static func system(fontSize: Double = AppSettings.defaultFontSize) -> EditorAppearance {
        EditorAppearance(
            fontSize: fontSize,
            background: .textBackgroundColor,
            text: .textColor,
            selection: .selectedTextBackgroundColor,
            lineHighlight: faintLine,
            indentGuide: faintGuide,
            lineNote: .tertiaryLabelColor,
            foldMark: .secondaryLabelColor,
            gutterText: .tertiaryLabelColor,
            gutterActiveText: .secondaryLabelColor,
            diffAdded: .systemGreen,
            diffModified: .systemBlue,
            diffDeleted: .systemRed,
            bracketMatch: faintYellow,
            tokens: [
                .keyword: .systemPink, .builtin: .systemPurple, .type: .systemTeal, .function: .systemBlue,
                .string: calmGreen, .number: .systemOrange, .comment: .secondaryLabelColor,
            ])
    }

    // Made once: two colors with a provider are never equal, and the editor would apply its appearance again
    // at every update of the window
    private static let faintLine = faint(.labelColor, 0.05)
    private static let faintGuide = faint(.labelColor, 0.14)
    private static let faintYellow = faint(.systemYellow, 0.35)
    /// Strings, and the code in Markdown, where whole paragraphs are in it: no signal color, and easy to read on
    /// the background of either appearance (a contrast of 5.8 and 8.2)
    private static let calmGreen = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.58, green: 0.76, blue: 0.51, alpha: 1)
            : NSColor(srgbRed: 0.18, green: 0.45, blue: 0.24, alpha: 1)
    }

    /// A system color at a part of its strength. `withAlphaComponent` alone gives the color of the appearance
    /// it is called in, light or dark, for good; this one asks again wherever it is drawn.
    private static func faint(_ color: NSColor, _ alpha: CGFloat) -> NSColor {
        NSColor(name: nil) { appearance in
            var faint = color
            appearance.performAsCurrentDrawingAppearance { faint = color.withAlphaComponent(alpha) }
            return faint
        }
    }
}
