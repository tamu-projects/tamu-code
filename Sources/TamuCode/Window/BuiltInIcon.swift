import SwiftUI
import TamuCore

/// One of the app's own icons: what is drawn, and the color family it is drawn in
struct BuiltInIcon: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case file(FileIconStyle.Glyph)
        /// A folder, drawn flat and filled, with its sign on the lower right corner when it has one
        case folder(isOpen: Bool, badge: FolderStyle.Badge?)
    }

    let kind: Kind
    /// nil: a folder without a color of its own
    let tint: FileTint?

    static func file(_ name: String, path: String? = nil) -> BuiltInIcon {
        let style = FileIconStyle.of(name, path: path)
        return BuiltInIcon(kind: .file(style.glyph), tint: style.tint)
    }

    /// The icon as it is in light or dark mode. Only a few logos differ.
    func shown(light: Bool) -> BuiltInIcon {
        guard !light, case .file(.logo(let logo, _)) = kind, logo.hasDarkVersion else { return self }
        return BuiltInIcon(kind: .file(.logo(logo, dark: true)), tint: tint)
    }

    /// The opened folder at the head of the tree is plain whatever it is called
    static func folder(_ name: String, isOpen: Bool, isRoot: Bool = false) -> BuiltInIcon {
        let style = isRoot ? nil : FolderStyle.of(name)
        return BuiltInIcon(kind: .folder(isOpen: isOpen, badge: style?.badge), tint: style?.tint)
    }
}

/// The app's own icons as small bitmaps, each drawn the first time a row shows it and then shared by all rows.
///
/// They are bitmaps because of what the views cost: with a symbol or several shapes in every row, a folder with
/// 18 rows took about 0.8 MB more. A bitmap takes 4 KB. What the system keeps of every symbol it has once drawn
/// stays either way, about 0.15 MB for each (`docs/measurements.md`). So the bitmaps are kept on disk too, and
/// the next launch reads them and leaves the symbols alone.
@MainActor
final class BuiltInIconImages {
    private struct Key: Hashable {
        let icon: BuiltInIcon
        /// The color itself, not only its family: another theme gets another image
        let color: Color
        let scale: CGFloat

        /// What the bitmap is called on disk. The same for the same icon as long as the app's executable is
        /// the same, which is as long as the cache asks for (`IconCache.stamp`).
        @MainActor var name: String { "\(icon) \(color.resolve(in: EnvironmentValues())) \(scale)" }
    }

    private var images: [Key: CGImage] = [:]
    private let cache: IconCache?
    private let write: @MainActor (@escaping @Sendable () -> Void) -> Void

    /// Without a cache every icon is drawn again in each launch. `write` runs what blocks on the disk away
    /// from the main thread.
    init(cache: IconCache? = nil,
         write: @escaping @MainActor (@escaping @Sendable () -> Void) -> Void = { work in Task.detached(priority: .utility) { work() } }) {
        self.cache = cache
        self.write = write
    }

    /// `scale` is how many pixels a point has on the screen the icon is for
    func image(_ icon: BuiltInIcon, theme: Theme, scale: CGFloat) -> CGImage? {
        let key = Key(icon: icon, color: theme.color(of: icon), scale: scale)
        if let image = images[key] { return image }
        let image = kept(key.name, scale: scale) ?? {
            let image = Self.draw(icon, theme: theme, scale: scale)
            if let image { keep(image, as: key.name) }
            return image
        }()
        images[key] = image
        return image
    }

    /// The library's image of an icon. Without a library (a view drawn on its own) nothing keeps the image, and
    /// it is drawn each time.
    static func image(_ icon: BuiltInIcon, from library: IconLibrary?, theme: Theme, light: Bool, scale: CGFloat) -> CGImage? {
        let icon = icon.shown(light: light)
        return library?.builtIn.image(icon, theme: theme, scale: scale) ?? draw(icon, theme: theme, scale: scale)
    }

    /// Read here and now, on the main thread: a few kilobytes, in less time than drawing the icon would take,
    /// and no row shows without its icon first
    func kept(_ name: String, scale: CGFloat) -> CGImage? {
        guard let cache else { return nil }
        let side = Self.side(scale)
        return cache.pixels(name, count: IconBitmap.byteCount(side: side)).flatMap { IconBitmap.image($0, side: side) }
    }

    func keep(_ image: CGImage, as name: String, if isWorthIt: @escaping @Sendable () -> Bool = { true }) {
        guard let cache, let pixels = IconBitmap.pixels(image) else { return }
        write { if isWorthIt() { cache.keep(pixels, as: name) } }
    }

    private static func side(_ scale: CGFloat) -> Int { Int((IconBitmap.points * scale).rounded(.up)) }

    /// Everything is laid out in points on a 16-point square, with the origin in the upper left corner
    static func draw(_ icon: BuiltInIcon, theme: Theme, scale: CGFloat) -> CGImage? {
        guard let context = IconBitmap.context(side: side(scale)) else { return nil }
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: scale, y: -scale)
        let color = theme.color(of: icon)
        // The images of the symbols, with the outlines read for them, are let go of here and not later
        autoreleasepool {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            switch icon.kind {
            case .file(let glyph): draw(glyph, color, theme.fileBadgeText(on: icon.tint ?? .gray), in: context)
            case .folder(let isOpen, let badge):
                drawFolder(isOpen: isOpen, badge: badge, color, theme.folderBadge(icon.tint), in: context)
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        return context.makeImage()
    }

    private static func draw(_ glyph: FileIconStyle.Glyph, _ color: Color, _ letterColor: Color, in context: CGContext) {
        let center = CGPoint(x: 8, y: 8)
        // The app's own marks leave half a point free on every side
        let mark = CGRect(x: 0.5, y: 0.5, width: 15, height: 15)
        switch glyph {
        case .symbol(let name):
            drawSymbol(name, Theme.Fonts.fileIcon, color, center: center, in: context)
        case .letters(let letters):
            fill(RoundedRectangle(cornerRadius: 3).path(in: CGRect(x: 1, y: 1, width: 14, height: 14)), color, in: context)
            let text = NSAttributedString(string: letters, attributes: [
                .font: Theme.Fonts.fileBadge(letters: letters.count), .foregroundColor: NSColor(cgColor: cgColor(letterColor)) ?? .white,
            ])
            let size = text.size()
            text.draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
        case .logo(let logo, let dark):
            guard let image = logo.image(dark: dark), image.size.width > 0, image.size.height > 0 else { return }
            // As large as a badge. A wide one takes the whole width: it would be too low to be read.
            let side: CGFloat = image.size.width > image.size.height * 1.3 ? 16 : 14
            let fit = side / max(image.size.width, image.size.height)
            let size = CGSize(width: image.size.width * fit, height: image.size.height * fit)
            context.interpolationQuality = .high
            image.draw(in: CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        case .gitLogo:
            let square = GitLogoSquare().path(in: mark)
            fill(square, color, in: context)
            context.saveGState()
            context.addPath(square.cgPath)
            context.clip()
            fill(GitGraph(inLogo: true).path(in: mark), .white, in: context)
            context.restoreGState()
        case .robot:
            fill(RobotHead().path(in: mark), color, in: context)
        }
    }

    private static func drawFolder(isOpen: Bool, badge: FolderStyle.Badge?, _ color: Color, _ badgeColor: Color,
                                   in context: CGContext) {
        let square = CGRect(x: 0, y: 0, width: 16, height: 16)
        // An open folder shows its back dimmed behind the flap
        fill(FolderBack().path(in: square), color.opacity(isOpen ? 0.45 : 1), in: context)
        if isOpen { fill(FolderFlap().path(in: square), color, in: context) }
        // On the lower right of the folder's body, reaching a little over its edge
        let center = CGPoint(x: 10.6, y: 10)
        switch badge {
        case .symbol(let name): drawSymbol(name, Theme.Fonts.folderBadge, badgeColor, center: center, in: context)
        case .gitGraph:
            fill(GitGraph().path(in: CGRect(x: center.x - 4.5, y: center.y - 4.5, width: 9, height: 9)), badgeColor, in: context)
        case nil: break
        }
    }

    private static func fill(_ path: Path, _ color: Color, in context: CGContext) {
        context.addPath(path.cgPath)
        context.setFillColor(cgColor(color))
        context.fillPath()
    }

    /// A system symbol in one color, its middle at `center`
    private static func drawSymbol(_ name: String, _ font: NSImage.SymbolConfiguration, _ color: Color, center: CGPoint,
                                   in context: CGContext) {
        // Some symbols are letters, which are those of the language the app speaks
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withLocale(.current)
            .withSymbolConfiguration(font.applying(.preferringMonochrome())) else { return }
        // In the middle by what the symbol says is its width, and on a whole pixel, as a view would place it
        let pixels = abs(context.ctm.a)
        let left = ((center.x - image.alignmentRect.width / 2) * pixels).rounded() / pixels - image.alignmentRect.minX
        let rect = CGRect(x: left, y: center.y - image.size.height / 2, width: image.size.width, height: image.size.height)
        // The symbol is drawn black and then colored, on a layer of its own: what is below it keeps its color
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        context.setBlendMode(.sourceIn)
        context.setFillColor(cgColor(color))
        context.fill(rect.insetBy(dx: -4, dy: -4))
        context.endTransparencyLayer()
    }

    /// The icons' colors are the same in light and dark mode, so the default environment resolves them. A logo that is
    /// not has two drawings (`BuiltInIcon.shown`).
    private static func cgColor(_ color: Color) -> CGColor { color.resolve(in: EnvironmentValues()).cgColor }
}

extension Theme {
    /// The color an icon is drawn in: its family's, or that of a folder without one
    func color(of icon: BuiltInIcon) -> Color { folder(icon.tint) }
}

/// Shows one of the app's own icons, 16 points wide and high
struct BuiltInIconView: View {
    let icon: BuiltInIcon
    @Environment(\.theme) private var theme
    @Environment(\.icons) private var icons
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var scale

    var body: some View {
        if let image = BuiltInIconImages.image(icon, from: icons, theme: theme, light: colorScheme == .light, scale: scale) {
            IconImage(image: image, scale: scale)
        } else {
            Color.clear.frame(width: IconBitmap.points, height: IconBitmap.points)
        }
    }
}
