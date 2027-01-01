import AppKit
import Observation
import TamuCore

/// The user's own icons as the windows show them: which image a file or folder gets (`IconIndex`), and the
/// images drawn ready for the screen. The disk is the business of `IconStore`; every change of it is made
/// away from the main thread, one after the other, and each brings back the index as it is afterwards.
///
/// Nothing is read at launch but the index, and that not on the main thread: until it has arrived, and
/// whenever there is none, the app's own icons show. An image is read and drawn the first time a row asks
/// for it, and kept as a small bitmap.
@MainActor
@Observable
final class IconLibrary {
    struct Environment: Sendable {
        /// Runs a change of the store away from the main thread
        var work: @MainActor (@escaping @Sendable () -> IconStore.Outcome) async -> IconStore.Outcome = { change in
            await Task.detached(priority: .utility) { change() }.value
        }
        /// Reads a stored image and draws it as a bitmap
        var draw: @MainActor (URL) async -> IconBitmap.Drawn? = { url in
            await SVGDrawer.away { IconBitmap.draw(url) }
        }

        static let live = Environment()
    }

    /// What a row shows
    enum Shown {
        /// The app's own icon: the user has chosen nothing for it, or the image could not be read
        case own
        /// The user's image, which is still being read: nothing shows, so that no other icon flashes up
        case pending
        case image(CGImage)
    }

    /// One stored image on its way to the screen. Each has its own, so that an image that arrives redraws
    /// only the rows that show it.
    @Observable
    final class Slot {
        fileprivate var image: CGImage?
        fileprivate var failed = false
    }

    private(set) var index = IconIndex()
    /// Why the last change was not made
    private(set) var failure: IconStore.Failure?
    /// Images the set that was read in last named and that were not taken
    private(set) var skipped = 0
    /// A change is under way
    var isBusy: Bool { pending > 0 }
    private var pending = 0
    @ObservationIgnored private var slots: [String: Slot] = [:]
    @ObservationIgnored private var last: Task<Void, Never>?
    @ObservationIgnored private let store: IconStore?
    @ObservationIgnored private let environment: Environment
    /// The app's own icons, for the rows the user has chosen nothing for
    @ObservationIgnored let builtIn: BuiltInIconImages

    /// Without a store there are no icons of the user's, and without a cache the app's own are drawn anew
    init(store: IconStore?, cache: IconCache? = nil, environment: Environment = .live) {
        self.store = store
        self.environment = environment
        builtIn = BuiltInIconImages(cache: cache)
    }

    /// Reads the index
    func load() {
        change(reporting: false) { IconStore.Outcome(index: $0.load()) }
    }

    func add(_ kind: IconIndex.Kind, _ name: String, image: URL, openImage: URL? = nil) {
        change { $0.add(kind, name, image: image, openImage: openImage) }
    }

    func remove(_ rule: IconIndex.Rule) {
        change { $0.remove(rule.kind, rule.name) }
    }

    func importPack(from folder: URL) {
        change { $0.importPack(from: folder) }
    }

    func removePack() {
        change { $0.removePack() }
    }

    /// The changes are made in the order they were asked for, and so are their results taken
    private func change(reporting: Bool = true, _ change: @escaping @Sendable (IconStore) -> IconStore.Outcome) {
        guard let store else { return }
        pending += 1
        let previous = last
        last = Task { [environment] in
            await previous?.value
            let outcome = await environment.work { change(store) }
            // The same index again must not redraw every row
            if index != outcome.index { index = outcome.index }
            if reporting {
                failure = outcome.failure
                skipped = outcome.skipped
            }
            pending -= 1
        }
    }

    // MARK: - For the rows

    func file(_ name: String, light: Bool) -> Shown {
        shown(index.file(named: name, light: light))
    }

    func folder(_ name: String, open: Bool, root: Bool, light: Bool) -> Shown {
        shown(index.folder(named: name, open: open, root: root, light: light))
    }

    /// A stored image, read the first time it is asked for
    func shown(_ stored: String?) -> Shown {
        guard let stored, let store else { return .own }
        let slot = slots[stored] ?? {
            let slot = Slot()
            slots[stored] = slot
            // The name is made from what is in the file, so a bitmap that was kept under it is this image
            slot.image = builtIn.kept(stored, scale: IconBitmap.scale)
            guard slot.image == nil else { return slot }
            Task { [environment, builtIn] in
                let drawn = await environment.draw(store.url(of: stored))
                slot.image = drawn?.image
                slot.failed = drawn == nil
                if let drawn, drawn.isIntact { builtIn.keep(drawn.image, as: stored) }
            }
            return slot
        }()
        if let image = slot.image { return .image(image) }
        return slot.failed ? .own : .pending
    }
}

/// A stored image drawn once, at the size icons have on a screen of double density. The rows then show a
/// bitmap of a few kilobytes instead of drawing the image's paths again and again.
enum IconBitmap {
    static let points: CGFloat = 16
    static let scale: CGFloat = 2

    /// `isIntact` tells whether the image was drawn from what the name of its file says (`IconStore.isIntact`)
    typealias Drawn = (image: CGImage, isIntact: Bool)

    /// A set of icons can be from anybody, and a small file can be a picture of any size, a PNG as well: none is drawn in
    /// this process
    nonisolated static func draw(_ url: URL, program: URL? = Bundle.main.executableURL) -> Drawn? {
        guard let stored = try? Data(contentsOf: url), stored.count <= IconStore.imageLimit,
              let image = SVGDrawer.picture(of: stored, asIcon: true, program: program).flatMap(square) else { return nil }
        return (image, IconStore.isIntact(stored, as: url.lastPathComponent))
    }

    nonisolated static func square(_ data: Data) -> CGImage? {
        guard let image = NSImage(data: data), image.isValid, image.size.width > 0, image.size.height > 0 else { return nil }
        let side = Int(points * scale)
        guard let context = context(side: side) else { return nil }
        // The whole image, in its own proportions, in the middle of the square
        let fit = min(CGFloat(side) / image.size.width, CGFloat(side) / image.size.height)
        let size = CGSize(width: image.size.width * fit, height: image.size.height * fit)
        let rect = CGRect(x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2,
                          width: size.width, height: size.height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        context.interpolationQuality = .high
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    /// An empty square to draw an icon on, `side` pixels wide and high
    nonisolated static func context(side: Int) -> CGContext? {
        CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space, bitmapInfo: info)
    }

    private nonisolated static var space: CGColorSpace { CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB() }
    private nonisolated static var info: UInt32 { CGImageAlphaInfo.premultipliedLast.rawValue }

    /// How many bytes the pixels of a square are: four for each, and nothing between the rows
    nonisolated static func byteCount(side: Int) -> Int { side * side * 4 }

    /// The pixels of an image that was drawn on such a square
    nonisolated static func pixels(_ image: CGImage) -> Data? {
        guard let data = image.dataProvider?.data as Data?, data.count == byteCount(side: image.width) else { return nil }
        return data
    }

    /// The image with these pixels
    nonisolated static func image(_ pixels: Data, side: Int) -> CGImage? {
        guard pixels.count == byteCount(side: side), let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
