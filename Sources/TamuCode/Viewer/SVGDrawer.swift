import AppKit

/// Draws an SVG in a process of its own: this same program, started with an argument.
///
/// How long drawing takes, and how much memory, is up to whoever made the file. A few lines of elements that use each
/// other took 17 GB in 12 seconds, and were not done. On another thread that would still take the app with it, and the
/// edits in its other tabs. The process watches itself: it ends when it has taken more than it may.
enum SVGDrawer {
    static let argument = "--draw-svg"
    /// In seconds, also of waiting: for a font that the system fetches first, for one. An SVG of 4 MB took 0.4; one of
    /// 1 MB in which every shape covers the others, 4.9.
    private static let timeLimit: UInt32 = 20
    /// In bytes. An SVG of 4 MB takes about 140 MB.
    private static let memoryLimit = 1 << 30
    /// In pixels: more than the pane has on most screens
    private static let longestSide: CGFloat = 4096

    static let live: @MainActor @Sendable (Data) async -> Data? = { svg in
        await Task.detached(priority: .userInitiated) { picture(of: svg) }.value
    }

    /// The picture as a PNG that knows its size in points; nil when the text is no SVG, or takes too much to draw.
    /// Blocks: call it off the main thread.
    static func picture(of svg: Data, program: URL? = Bundle.main.executableURL) -> Data? {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = program
        process.arguments = [argument]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard program != nil, (try? process.run()) != nil else { return nil }
        let text = input.fileHandleForWriting
        // It can be gone before it has read everything: that is an error here, not a signal that ends the app
        _ = fcntl(text.fileDescriptor, F_SETNOSIGPIPE, 1)
        try? text.write(contentsOf: svg)
        try? text.close()
        let png = try? output.fileHandleForReading.readToEnd()
        process.waitUntilExit()
        return process.terminationReason == .exit && process.terminationStatus == 0 ? png : nil
    }

    /// What the process does: an SVG comes in, a PNG goes out
    static func run() -> Never {
        alarm(timeLimit) // the signal ends the process
        Thread.detachNewThread {
            var usage = rusage()
            while getrusage(RUSAGE_SELF, &usage) == 0, usage.ru_maxrss < memoryLimit { usleep(10_000) }
            _exit(1)
        }
        guard let svg = try? FileHandle.standardInput.readToEnd(), let png = draw(svg),
              (try? FileHandle.standardOutput.write(contentsOf: png)) != nil else { exit(1) }
        exit(0)
    }

    private static func draw(_ svg: Data) -> Data? {
        guard let image = NSImage(data: svg), image.isValid, image.size.width > 0, image.size.height > 0 else { return nil }
        let size = image.size, scale = min(2, longestSide / max(size.width, size.height))
        let width = max(Int((size.width * scale).rounded()), 1), height = max(Int((size.height * scale).rounded()), 1)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        guard let drawn = context.makeImage() else { return nil }
        let bitmap = NSBitmapImageRep(cgImage: drawn)
        bitmap.size = size
        return bitmap.representation(using: .png, properties: [:])
    }
}
