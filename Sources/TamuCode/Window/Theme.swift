import SwiftUI
import TamuCore

/// Every color and size the window draws with. The views take them from here and write none of their own, so
/// the look can be changed in this one file.
///
/// The values are provisional: system colors, which follow light and dark mode by themselves, and sizes close
/// to those of the previous app. The editor's own colors are in `EditorAppearance`, which this hands out.
struct Theme: Equatable, Sendable {
    var sidebar = Color(nsColor: .windowBackgroundColor)
    var bar = Color(nsColor: .windowBackgroundColor)
    var content = Color(nsColor: .textBackgroundColor)
    var border = Color(nsColor: .separatorColor)
    var text = Color.primary
    var textMuted = Color.secondary
    var accent = Color.accentColor
    /// The number on a count badge, which is filled with the accent color
    var badgeText = Color.white
    /// The selected row of a list (the file of the active tab, the selected commit)
    var rowSelection = Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
    /// The folder of the file tree that a dragged entry would go into
    var dropTarget = Color.accentColor.opacity(0.25)
    /// The selected row of the palette, which has the keyboard
    var paletteSelection = Color(nsColor: .selectedContentBackgroundColor).opacity(0.35)
    /// Behind the tab that is shown, and behind a tab under the pointer
    var tabShown = Color(nsColor: .controlColor)
    var tabHover = Color.primary.opacity(0.07)
    var panel = Color(nsColor: .windowBackgroundColor)
    var field = Color(nsColor: .textBackgroundColor)
    var searchMatch = Color.yellow.opacity(0.4)
    var warning = Color.yellow
    /// How strongly a file or folder that git ignores shows in the file tree
    var ignoredOpacity = 0.45
    /// The folders of the file tree that have no color of their own
    var folder = Color(red: 0.35, green: 0.61, blue: 0.89)

    /// The color of a folder in the file tree: its family's when it has one (a well-known name)
    func folder(_ tint: FileTint?) -> Color { tint.map(fileTint) ?? folder }
    /// The sign on a folder's corner: the folder's color, lightened until it stands out on it
    func folderBadge(_ tint: FileTint?) -> Color { folder(tint).mix(with: .white, by: 0.8) }
    /// The lanes of the commit graph take these in turn
    var graphLanes: [Color] = [.blue, .purple, .green, .orange, .red, .teal]

    func lane(_ index: Int) -> Color { graphLanes[index % graphLanes.count] }

    /// The color of a file's icon in the file tree
    func fileTint(_ tint: FileTint) -> Color {
        switch tint {
        case .gray: Color(red: 0.56, green: 0.60, blue: 0.65)
        case .red: Color(red: 0.90, green: 0.30, blue: 0.26)
        case .orange: Color(red: 0.96, green: 0.49, blue: 0.16)
        case .yellow: Color(red: 0.92, green: 0.72, blue: 0.08)
        case .green: Color(red: 0.30, green: 0.69, blue: 0.31)
        case .teal: Color(red: 0.15, green: 0.65, blue: 0.62)
        case .blue: Color(red: 0.26, green: 0.59, blue: 0.96)
        case .indigo: Color(red: 0.40, green: 0.45, blue: 0.80)
        case .purple: Color(red: 0.64, green: 0.38, blue: 0.76)
        case .pink: Color(red: 0.91, green: 0.33, blue: 0.56)
        case .brown: Color(red: 0.60, green: 0.45, blue: 0.38)
        case .git: Color(red: 0.941, green: 0.318, blue: 0.200)
        case .brand(let brand): brand.color
        }
    }

    /// The background of an added and of a removed line of a diff
    var diffAdded = Color.green.opacity(0.16)
    var diffRemoved = Color.red.opacity(0.16)

    /// What differs from the last commit: the name and the letter of a file, in the file tree and in the git panel.
    /// Darker or lighter than the tints of the icons, because names are read in them.
    var changeModified = Self.color(light: (0.56, 0.31, 0), dark: (0.89, 0.70, 0.40))
    var changeNew = Self.color(light: (0.12, 0.43, 0.17), dark: (0.49, 0.78, 0.50))
    var changeWarning = Self.color(light: (0.73, 0.12, 0.12), dark: (0.97, 0.58, 0.55))

    func change(_ status: ChangedFile.Status) -> Color {
        switch status {
        case .modified: changeModified
        case .added, .untracked: changeNew
        case .deleted, .conflicted: changeWarning
        }
    }

    /// The letters of a badge icon, on a square of the given color
    func fileBadgeText(on tint: FileTint) -> Color {
        let isLight = if case .brand(let brand) = tint { brand.isLight } else { tint == .yellow }
        return isLight ? Color.black.opacity(0.8) : .white
    }

    /// Liquid Glass on the panels that float over the window's content. Off draws them flat, as they were
    /// before glass came in. Only the palette so far: it is the one surface with content behind it. (The glass
    /// behind the window's buttons in full screen, `FullScreenButtons`, does not depend on this.)
    var glass = true
    /// The corners of the palette and of its input field, which sits 6 points inside it
    var paletteCorner: CGFloat { glass ? 16 : 8 }
    var paletteFieldCorner: CGFloat { glass ? 10 : 5 }

    /// The sidebar and the editor area as islands: two surfaces with rounded corners and a gap around them,
    /// on a backdrop that also lies behind the title bar and the status bar. Off draws the window as it was
    /// before: the surfaces edge to edge, divided by lines. Everything below follows from this one switch,
    /// and by values only (a gap of nothing, a square corner), so that the views are the same either way.
    var islands = true
    var islandGap: CGFloat { islands ? 8 : 0 }
    var islandCorner: CGFloat { islands ? 10 : 0 }
    /// What shows around and between the islands. Darker than the islands in both appearances.
    var backdrop: Color { islands ? Self.gray(light: 0.925, dark: 0.06) : .clear }
    /// The sidebar's surface. As an island it stands a little apart from the editor's.
    var sidebarSurface: Color { islands ? Self.gray(light: 0.965, dark: 0.135) : sidebar }
    /// Behind the tabs. As part of the editor's island it is of one piece with the content below.
    var tabStrip: Color { islands ? content : bar }
    /// Behind the tab that is shown. On the island's white strip the plain one would not show in a light
    /// window: there it is a light gray.
    var tabPlate: Color {
        guard islands else { return tabShown }
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .controlColor : NSColor(white: 0.925, alpha: 1)
        })
    }
    /// What lies in the title bar, and its rim: the groove of the projects, the round buttons, the search button
    var titleBarItem = Self.gray(light: 0.875, dark: 0.125)
    var titleBarItemEdge = Self.gray(light: 0.82, dark: 0.21)
    /// The project that is shown stands out of the groove. The light on its rim comes from above and below.
    var projectPlate = Self.gray(light: 1, dark: 0.225)
    var projectPlateEdge: LinearGradient {
        LinearGradient(colors: [Self.gray(light: 0.8, dark: 0.52), Self.gray(light: 0.86, dark: 0.3),
                                Self.gray(light: 0.74, dark: 0.42)], startPoint: .top, endPoint: .bottom)
    }
    /// The title bar and the status bar lie on the backdrop
    var titleBar: Color { islands ? .clear : bar }
    var statusBar: Color { islands ? .clear : bar }
    /// The strip between the sidebar and the editor that is dragged to resize the sidebar: the gap itself
    var sidebarEdgeWidth: CGFloat { islands ? islandGap : 5 }
    /// The lines that divide the surfaces where they touch; islands are divided by the gap
    var dividerWidth: CGFloat { islands ? 0 : 1 }

    private static func gray(light: CGFloat, dark: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            NSColor(white: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light, alpha: 1)
        })
    }

    private typealias Parts = (red: CGFloat, green: CGFloat, blue: CGFloat)

    private static func color(light: Parts, dark: Parts) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let parts = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: parts.red, green: parts.green, blue: parts.blue, alpha: 1)
        })
    }

    @MainActor
    func editor(fontSize: Double, indentGuides: Bool = true) -> EditorAppearance {
        var appearance = EditorAppearance.system(fontSize: fontSize)
        // The user's setting: without a color the editor draws no guides
        if !indentGuides { appearance.indentGuide = .clear }
        return appearance
    }

    static let provisional = Theme()

    /// Sizes, in points
    enum Metrics {
        /// The smallest the window can be, its title bar not counted
        static let windowMinimum = CGSize(width: 640, height: 400)
        static let windowDefault = CGSize(width: 1100, height: 720)
        /// As much room above and below what lies in the row as the islands have around them. The system's title bar
        /// is 32 points high; `WindowButtons` puts the window's buttons in the middle of this row.
        static let titleBarHeight: CGFloat = titleBarItemHeight + 2 * titleBarTrailing
        /// The first of the window's buttons is as far from the left edge as from the upper one
        static let windowButtonsLeading: CGFloat = 13
        /// What the window's buttons take at the left end of the title bar, with some room after them
        static let windowButtonsWidth: CGFloat = 84
        /// How far the glass behind them in full screen reaches beyond them: as high as what lies beside it
        static let windowButtonsGlass = CGSize(width: 5, height: 5)
        static let sidebarWidth: ClosedRange<CGFloat> = 180...640
        static let sidebarDefaultWidth: CGFloat = 260

        // The two distances that everything in the sidebar, the strips above it and the palette keeps from its edges
        /// From the edge to the mark of a row, to the first tab, to a field; and above the first row of a list
        static let listInset: CGFloat = 6
        /// From the edge to where icons and text begin and end
        static let contentInset: CGFloat = 14
        /// The corners of the mark of a row
        static let rowCorner: CGFloat = 6
        /// Between the icon, the name and what else is in a row
        static let rowSpacing: CGFloat = 6

        /// The strip above the sidebar and above the editor; the two line up
        static let barHeight: CGFloat = 36
        /// A tab is a rounded shape inside the strip, with this much between two of them and before the first
        static let tabHeight: CGFloat = 24
        static let tabCorner: CGFloat = 7
        static let tabSpacing: CGFloat = 2
        static let tabRowPadding: CGFloat = listInset
        /// The projects share the width of their groove evenly. Below this a tab gets no narrower: they are
        /// scrolled then.
        static let projectTabMinimum: CGFloat = 96
        /// A tab narrower than this does not show its key
        static let projectKeyMinimum: CGFloat = 140
        /// The height of a project's tab, and how far it is inside the groove on all sides
        static let projectTabHeight: CGFloat = 20
        static let projectTabInset: CGFloat = 2
        /// How far above or below the groove a dragged project leaves it, and how wide its tab is out there at most
        static let tearDistance: CGFloat = 20
        static let projectTornWidth: CGFloat = 220
        /// How much is left to see of a window that goes into the one behind it when it is let go of
        static let joiningAlpha: CGFloat = 0.45
        static let statusBarHeight: CGFloat = 30
        /// On each side of an item of the status bar. It belongs to the item: a click there counts.
        static let statusItemPadding: CGFloat = 8
        /// What lies in the title bar is this high: the groove of the projects, the round buttons beside it, and the
        /// search button at the right end
        static let titleBarItemHeight: CGFloat = 24
        static let titleBarSpacing: CGFloat = 6
        static let commandCenterWidth: CGFloat = 150
        /// From the search button, and from the palette below it, to the window's right edge; the gap of the islands
        static let titleBarTrailing: CGFloat = 8
        /// What stays empty in the title bar at least: the window is moved by it
        static let titleBarFree: CGFloat = 40
        /// A count badge is a circle of this size for one digit, and wider for more
        static let badgeHeight: CGFloat = 13
        static let rowHeight: CGFloat = 22
        /// The title of a part of a list, with more room than a row has
        static let sectionHeight: CGFloat = 28
        static let indent: CGFloat = 12
        static let commitRowHeight: CGFloat = 24
        static let laneWidth: CGFloat = 14
        /// The radius of a commit's dot in the graph
        static let nodeRadius: CGFloat = 4
        static let paletteWidth: CGFloat = 620
        /// From the title bar down to the palette
        static let paletteTop: CGFloat = 6
        static let paletteRowHeight: CGFloat = 26
        static let paletteRows = 12
        /// The column of a line number in a diff
        static let diffNumberWidth: CGFloat = 46
    }

    /// How things move. Change the feel of the tabs here.
    enum Motion {
        /// Tabs making room, coming and going, and the mark of the shown tab travelling: a spring that settles
        /// quickly with a hint of bounce
        static let tab = Animation.spring(duration: 0.3, bounce: 0.15)
        /// The sidebar sliding out and in. It must not go past its end, as a spring can: what moves is a width.
        static let sidebar = Animation.easeOut(duration: 0.25)
        /// The highlight under the pointer
        static let hover = Animation.easeOut(duration: 0.12)
        /// How long the pointer rests on a button before its tooltip (the command and its shortcut) comes
        /// up, in milliseconds. The system's own wait is 1,500.
        static let tooltipDelay = 500
    }

    enum Fonts {
        static let body = Font.system(size: 13)
        static let small = Font.system(size: 12)
        static let caption = Font.system(size: 11)
        static let code = Font.system(size: 11, design: .monospaced)
        /// The lines of a diff, at the editor's font size
        static func diff(size: Double) -> Font { .system(size: size, design: .monospaced) }
        /// The names in the file tree, which AppKit draws: the size of `body`. The opened folder's stands out.
        static var treeRow: NSFont { .systemFont(ofSize: 13) }
        static var treeRoot: NSFont { .systemFont(ofSize: 13, weight: .semibold) }
        /// The letter at the end of a changed file's row
        static let change = Font.system(size: 11, weight: .semibold, design: .monospaced)
        static var treeChange: NSFont { .monospacedSystemFont(ofSize: 11, weight: .semibold) }
        /// The app's own icons are drawn with AppKit (`BuiltInIconImages`): a file's symbol, the symbol on a
        /// folder's corner, and the letters of a badge
        static var fileIcon: NSImage.SymbolConfiguration { .init(pointSize: 11, weight: .medium) }
        static var folderBadge: NSImage.SymbolConfiguration { .init(pointSize: 6.5, weight: .bold) }
        /// Three letters have to be smaller to fit
        static func fileBadge(letters: Int) -> NSFont {
            let size = letters > 2 ? 6.5 : 8
            let plain = NSFont.systemFont(ofSize: size, weight: .heavy)
            return plain.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? plain
        }
        /// The number on a count badge (the changed files on the git panel's icon)
        static let badge = Font.system(size: 9, weight: .bold)
    }
}

extension View {
    /// The mark of a row in a list, inside the list's edges. `.clear` for a row that has none.
    func rowMark(_ color: Color) -> some View {
        background(RoundedRectangle(cornerRadius: Theme.Metrics.rowCorner, style: .continuous).fill(color)
            .padding(.horizontal, Theme.Metrics.listInset))
            .contentShape(Rectangle())
    }

    /// One of the window's islands: its corners rounded, and a hairline around it. With islands off in the
    /// theme the corner is square and the line cannot be seen: the view is drawn as it was.
    func island(_ theme: Theme) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.islandCorner, style: .continuous)
        return clipShape(shape)
            .overlay(shape.strokeBorder(theme.border.opacity(theme.islands ? 0.6 : 0), lineWidth: 0.5))
    }

    /// What lies in the title bar: a groove or a button with round ends, and a hairline around it.
    /// Ends of the continuous style have a stray upright line beside them when they are outlined this thinly.
    func titleBarItem(_ theme: Theme) -> some View {
        let shape = Capsule(style: .circular)
        return background(theme.titleBarItem)
            .clipShape(shape)
            .contentShape(shape)
            .overlay(shape.strokeBorder(theme.titleBarItemEdge, lineWidth: 0.5))
    }

    /// The backdrop of the islands behind the whole window, the title bar included. The window is left as it
    /// is with islands off. (The one place that branches on the switch instead of taking a value from it: a
    /// window has no "no background" to hand it. The switch does not change while the app runs; if it ever
    /// does, this must not wrap the window's views anew.)
    ///
    /// It takes no clicks. SwiftUI tells the system in which parts of the title bar a drag does not move the
    /// window: where there is something that takes clicks. With a color that takes them all over the window it
    /// names none, and a drag of a project's tab moved the window.
    @ViewBuilder
    func windowBackdrop(_ theme: Theme) -> some View {
        if theme.islands {
            background { theme.backdrop.ignoresSafeArea().allowsHitTesting(false) }
                .containerBackground(theme.backdrop, for: .window)
        } else {
            self
        }
    }

    /// The surface of a panel that floats over the window's content: glass, or with glass off in the theme the
    /// flat panel with its border and shadow. What the panel draws outside its corners is cut off either way.
    @ViewBuilder
    func floatingPanel(_ theme: Theme, cornerRadius: CGFloat) -> some View {
        if theme.glass {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            // The flat panel's fill took the clicks between its rows. Glass has no fill, so the shape takes
            // them: a click in the panel's padding must not reach what lies under the panel.
            clipShape(shape).contentShape(shape).glassEffect(.regular, in: shape)
        } else {
            let shape = RoundedRectangle(cornerRadius: cornerRadius)
            background(shape.fill(theme.panel))
                .clipShape(shape)
                .overlay(shape.stroke(theme.border))
                .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
        }
    }
}

/// The colors that languages, tools and products go by, for the icons of their files: the value of a case is its red,
/// green and blue. As their owners give them (by way of Simple Icons), except where a comment says otherwise. A brand whose color is black, or
/// too dark for dark mode, is not here: its files take one of the plain families.
enum Brand: UInt32, Sendable {
    // Assistants
    case claude = 0xD97757, gemini = 0x8E75B2
    // Languages
    case bash = 0x4EAA25, c = 0xA8B9CC, clojure = 0x5881D8, cpp = 0x00599C, csharp = 0x512BD4, css = 0x663399, dart = 0x0175C2
    case elixir = 0x8847B9, elm = 0x1293D8, erlang = 0xA90533, fortran = 0x734F96, fsharp = 0x378BBA, gleam = 0xFFAFF3
    case go = 0x00ADD8, graphql = 0xE10098, groovy = 0x4298B8, haskell = 0x5D4F85, html = 0xE34F26, java = 0xE76F00
    case javascript = 0xF7DF1E
    case julia = 0x9558B2, kotlin = 0x7F52FF, latex = 0x008080, nim = 0xFFE953, ocaml = 0xEC6813, perl = 0x0073A1
    case php = 0x777BB4, python = 0x3776AB, r = 0x276DC3, racket = 0x9F1D20, ruby = 0xCC342D, sass = 0xCC6699
    case scala = 0xDC322F, svg = 0xFFB13B, swift = 0xF05138, toml = 0x9C4121, typescript = 0x3178C6, typst = 0x239DAD
    case wasm = 0x654FF0, xml = 0x005FAD, yaml = 0xCB171E, zig = 0xF7A41D
    // Frameworks and what comes with them
    case astro = 0xBC52EE, babel = 0xF9DC3E, cucumber = 0x23D96C, cypress = 0x69D3A7, django = 0x092E20
    case electron = 0x47848F, jest = 0xC21325, laravel = 0xFF2D20
    case mocha = 0x8D6748, nest = 0xE0234E, node = 0x5FA04E, playwright = 0x2EAD33, postcss = 0xDD3A0A, pytest = 0x0A9EDC, rails = 0xD30001
    case react = 0x61DAFB, svelte = 0xFF3E00, tailwind = 0x06B6D4, vue = 0x4FC08D, wordpress = 0x21759B
    // Packages and building
    case bazel = 0x43A047, cmake = 0x064F8C, cocoapods = 0xEE3322, composer = 0x885630, homebrew = 0xFBB040, npm = 0xCB3837
    case pnpm = 0xF69220, poetry = 0x60A5FA, renovate = 0x308BE3, uv = 0xDE5FE9, yarn = 0x2C8EBB
    // Servers, databases and where things run
    case ansible = 0xEE0000, bitbucket = 0x0052CC, caddy = 0x1F88C0
    case cloudflare = 0xF38020, docker = 0x6172FF, firebase = 0xDD2C00, gitlab = 0xFC6D26, haproxy = 0x169BD6
    case jenkins = 0xD24939, kubernetes = 0x326CE5, mysql = 0x4479A1, nginx = 0x009639
    case postgres = 0x4169E1, redis = 0xFF4438, serverless = 0xFD5750, terraform = 0x844FBA, traefik = 0x24A1C1
    case travis = 0x3EAAAF, vagrant = 0x1868F2
    // Apps whose documents these are
    case blender = 0xE87D0D, figma = 0xF24E1E, jupyter = 0xF37626, vim = 0x019733
    // No value of the owner's was found for these. They are in common use; Apache's is the red of the web server's logo.
    case apache = 0xD22128, azure = 0x0078D7, excel = 0x217346, handlebars = 0xF0772B, netlify = 0x00C7B7
    case powerpoint = 0xB7472A, powershell = 0x5391FE, twig = 0xBACF29, visualBasic = 0x945DB7, word = 0x2B579A

    private var parts: (red: Double, green: Double, blue: Double) {
        (Double(rawValue >> 16) / 255, Double(rawValue >> 8 & 0xFF) / 255, Double(rawValue & 0xFF) / 255)
    }

    fileprivate var color: Color { Color(red: parts.red, green: parts.green, blue: parts.blue) }

    /// White letters could not be read on it
    fileprivate var isLight: Bool { 0.299 * parts.red + 0.587 * parts.green + 0.114 * parts.blue > 0.65 }
}

extension EnvironmentValues {
    @Entry var theme = Theme.provisional
}
