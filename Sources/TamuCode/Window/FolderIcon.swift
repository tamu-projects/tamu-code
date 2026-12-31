import SwiftUI

/// How a folder with a well-known name (sources, tests, documents, …) is told apart, whatever its case: a
/// color family and a small sign on its corner. Any other folder has neither and takes the theme's plain
/// folder color. One dictionary lookup per row.
struct FolderStyle: Equatable, Sendable {
    enum Badge: Hashable, Sendable {
        case symbol(String)
        case gitGraph
    }

    let tint: FileTint
    let badge: Badge

    static func of(_ name: String) -> FolderStyle? { byName[name.lowercased()] }

    static let byName: [String: FolderStyle] = {
        var table: [String: FolderStyle] = [:]
        func add(_ names: String, _ tint: FileTint, _ badge: Badge) {
            for name in names.split(separator: " ") { table[String(name)] = FolderStyle(tint: tint, badge: badge) }
        }
        // The code itself, and its parts by what they do
        add("src source sources lib libs app apps pkg internal cmd core common shared features", .green,
            .symbol("chevron.left.forwardslash.chevron.right"))
        add("components widgets plugins extensions addons", .teal, .symbol("puzzlepiece.fill"))
        add("views pages layouts screens ui", .blue, .symbol("macwindow"))
        add("utils util utilities helpers hooks", .brown, .symbol("wrench.fill"))
        add("api routes router server backend services controllers middleware", .indigo, .symbol("server.rack"))
        add("models model entities schemas schema types typings interfaces", .orange, .symbol("square.stack.3d.up.fill"))
        add("store stores state redux context contexts", .purple, .symbol("tray.full.fill"))
        add("client frontend web", .blue, .symbol("globe"))
        add("ios android mobile", .gray, .symbol("smartphone"))
        add("macos windows linux desktop", .gray, .symbol("desktopcomputer"))
        // Around the code
        add("test tests __tests__ spec specs e2e fixtures mocks __mocks__ cypress playwright", .teal, .symbol("flask.fill"))
        add("doc docs documentation notebooks", .indigo, .symbol("doc.text.fill"))
        add("examples example samples sample demo demos", .yellow, .symbol("lightbulb.fill"))
        add("script scripts bin tools", .brown, .symbol("terminal.fill"))
        add("config configs conf settings .config .vscode .idea .devcontainer", .yellow, .symbol("gearshape.fill"))
        add("i18n l10n locales locale lang langs translations", .blue, .symbol("globe"))
        add("database db sql migrations data datasets", .pink, .symbol("cylinder.fill"))
        add("auth security secrets keys certs", .red, .symbol("lock.fill"))
        add("docker .docker", .brand(.docker), .symbol("shippingbox.fill"))
        add("kubernetes k8s helm", .brand(.kubernetes), .symbol("cloud.fill"))
        add("terraform", .brand(.terraform), .symbol("cloud.fill"))
        add("nginx", .brand(.nginx), .symbol("server.rack"))
        add("apache apache2 httpd", .brand(.apache), .symbol("server.rack"))
        add("infra infrastructure deploy deployment deployments", .blue, .symbol("cloud.fill"))
        add("ci .circleci workflows .husky", .orange, .symbol("arrow.triangle.2.circlepath"))
        // What is shown and heard
        add("assets images img icons resources public static", .purple, .symbol("photo.fill"))
        add("design themes theme", .purple, .symbol("paintpalette.fill"))
        add("styles css scss", .pink, .symbol("paintbrush.fill"))
        add("fonts", .red, .symbol("textformat"))
        add("audio sounds sound music", .pink, .symbol("waveform"))
        add("video videos movies", .pink, .symbol("film.fill"))
        add("templates template", .orange, .symbol("doc.on.doc.fill"))
        // The tools that read the folder
        add(".github .gitlab .git", .git, .gitGraph)
        add(".claude", .brand(.claude), .symbol("sparkles"))
        add(".gemini", .brand(.gemini), .symbol("sparkles"))
        add(".cursor .codex .agents .windsurf", .purple, .symbol("sparkles"))
        // What is built, fetched or kept, not written
        add("node_modules vendor pods packages modules build dist out target .build .swiftpm deriveddata", .gray,
            .symbol("shippingbox.fill"))
        add("generated gen __generated__ venv .venv env __pycache__ .next .nuxt .turbo .gradle .dart_tool .cache cache",
            .gray, .symbol("shippingbox.fill"))
        add("tmp temp logs log coverage", .gray, .symbol("clock.fill"))
        add("archive archives backup backups", .brown, .symbol("archivebox.fill"))
        return table
    }()
}

/// The icon of a folder in the file tree: the image the user chose for its name, or else the app's own
/// folder in the color and with the sign of a well-known name. The opened folder at the head of the tree is
/// plain whatever it is called.
struct TreeFolderIcon: View {
    let name: String
    let isOpen: Bool
    var isRoot = false
    @Environment(\.icons) private var icons
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        switch icons?.folder(name, open: isOpen, root: isRoot, light: colorScheme == .light) ?? .own {
        case .image(let image): IconImage(image: image)
        case .pending: Color.clear.frame(width: 16, height: 16)
        case .own: BuiltInIconView(icon: .folder(name, isOpen: isOpen, isRoot: isRoot))
        }
    }
}

/// The folder's tab and body in one outline. This and the flap are the app's own, on a 16-point grid.
struct FolderBack: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = rect.width / 16
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * unit, y: rect.minY + y * unit) }
        var path = Path()
        path.move(to: point(1.5, 4.0))
        path.addQuadCurve(to: point(2.8, 2.7), control: point(1.5, 2.7))
        path.addLine(to: point(5.9, 2.7))
        path.addLine(to: point(7.6, 4.4))
        path.addLine(to: point(13.2, 4.4))
        path.addQuadCurve(to: point(14.5, 5.7), control: point(14.5, 4.4))
        path.addLine(to: point(14.5, 12.0))
        path.addQuadCurve(to: point(13.2, 13.3), control: point(14.5, 13.3))
        path.addLine(to: point(2.8, 13.3))
        path.addQuadCurve(to: point(1.5, 12.0), control: point(1.5, 13.3))
        path.closeSubpath()
        return path
    }
}

/// The front of an open folder, leaning to the right
struct FolderFlap: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = rect.width / 16
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * unit, y: rect.minY + y * unit) }
        var path = Path()
        path.move(to: point(4.4, 6.9))
        path.addLine(to: point(15.0, 6.9))
        path.addQuadCurve(to: point(15.7, 7.9), control: point(16.0, 6.9))
        path.addLine(to: point(14.2, 12.5))
        path.addQuadCurve(to: point(13.1, 13.3), control: point(13.9, 13.3))
        path.addLine(to: point(2.2, 13.3))
        path.addQuadCurve(to: point(1.7, 12.4), control: point(1.4, 13.3))
        path.addLine(to: point(3.4, 7.6))
        path.addQuadCurve(to: point(4.4, 6.9), control: point(3.7, 6.9))
        path.closeSubpath()
        return path
    }
}
