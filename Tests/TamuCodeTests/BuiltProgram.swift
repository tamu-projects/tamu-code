import Foundation

/// The app as it was built along with the tests. In the tests the running program is another one, which cannot draw an SVG
/// when it is started again (`SVGDrawer`).
let builtProgram = Bundle(for: BundleMark.self).bundleURL.deletingLastPathComponent().appendingPathComponent("TamuCode")
private final class BundleMark {}

/// Ten elements that each use ten others, nine times over: 2 KB that take all the memory there is, and never come to an end
let endlessSVG: String = {
    var text = "<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" width=\"9\" height=\"9\"><defs><g id=\"a0\"><rect width=\"5\" height=\"5\"/></g>"
    for level in 1...9 {
        text += "<g id=\"a\(level)\">" + String(repeating: "<use xlink:href=\"#a\(level - 1)\"/>", count: 10) + "</g>"
    }
    return text + "</defs><use xlink:href=\"#a9\"/></svg>"
}()
