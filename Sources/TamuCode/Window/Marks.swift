import SwiftUI

/// The marks the window draws itself, as shapes on a 16-point grid: the app carries no images.

/// Three commits joined by a trunk and a branch. On its own it is the sign for git in the sidebar's switch and
/// the status bar; with `inLogo` it has the proportions it has inside the Git logo, where a stub also runs on
/// from the top commit to the edge.
struct GitGraph: Shape {
    var inLogo = false

    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 16
        let origin = CGPoint(x: rect.midX - 8 * unit, y: rect.midY - 8 * unit)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: origin.x + x * unit, y: origin.y + y * unit) }
        // Measured on the logo; on its own the graph is drawn larger and fills the grid
        let top = inLogo ? point(8.02, 4.93) : point(5.2, 3.4)
        let side = inLogo ? point(11.18, 8.07) : point(10.8, 9.0)
        let bottom = inLogo ? point(8.02, 11.22) : point(5.2, 12.6)
        let radius = (inLogo ? 1.15 : 1.75) * unit
        let width = (inLogo ? 0.96 : 1.35) * unit

        var lines = Path()
        lines.move(to: inLogo ? point(3.5, 0.41) : top)
        lines.addLine(to: top)
        lines.addLine(to: side)
        lines.move(to: top)
        lines.addLine(to: bottom)
        // Joined as areas: outlines added to one path could run opposite ways and cancel where they overlap
        var path = lines.strokedPath(StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        for center in [top, side, bottom] {
            path = path.union(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                     width: radius * 2, height: radius * 2)))
        }
        return path
    }
}

/// Three commits on one line, each with its message beside it: the sign for the commit graph in the sidebar's switch,
/// in the weight of the sign for git next to it
struct CommitLog: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 16
        let origin = CGPoint(x: rect.midX - 8 * unit, y: rect.midY - 8 * unit)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: origin.x + x * unit, y: origin.y + y * unit) }
        let rows: [CGFloat] = [2.8, 8, 13.2], line: CGFloat = 3.4, radius = 1.75 * unit
        var lines = Path()
        lines.move(to: point(line, rows[0]))
        lines.addLine(to: point(line, rows[2]))
        for (row, end) in zip(rows, [14.2, 11.8, 13.2] as [CGFloat]) {
            lines.move(to: point(7.6, row))
            lines.addLine(to: point(end, row))
        }
        // Joined as areas, as in `GitGraph`
        var path = lines.strokedPath(StrokeStyle(lineWidth: 1.35 * unit, lineCap: .round))
        for row in rows {
            let center = point(line, row)
            path = path.union(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                     width: radius * 2, height: radius * 2)))
        }
        return path
    }
}

/// The square of the Git logo, which stands on its corner. The logo is the graph in white on this square, cut
/// off at the square's edge (`BuiltInIconImages`).
/// (Git Logo by Jason Long, licensed under the Creative Commons Attribution 3.0 Unported License; redrawn here.)
struct GitLogoSquare: Shape {
    func path(in rect: CGRect) -> Path {
        // The square's side and corner, measured on the logo, on the 16-point grid
        let unit = min(rect.width, rect.height) / 16
        let side = 11.26 * unit
        let square = RoundedRectangle(cornerRadius: 0.93 * unit)
            .path(in: CGRect(x: -side / 2, y: -side / 2, width: side, height: side))
        return square.applying(CGAffineTransform(translationX: rect.midX, y: rect.midY).rotated(by: .pi / 4))
    }
}

/// A robot's head, for what is written for coding agents (AGENTS.md): a wide head on a neck and shoulders,
/// with one visor across it and two pupils in the visor. Designed here from nothing but that description,
/// without another drawing to go by; it is nobody's mark.
struct RobotHead: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 16
        let origin = CGPoint(x: rect.midX - 8 * unit, y: rect.midY - 8 * unit)
        func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            CGRect(x: origin.x + x * unit, y: origin.y + y * unit, width: width * unit, height: height * unit)
        }
        var head = Path(roundedRect: box(2.4, 2.6, 11.2, 8.2), cornerRadius: 2.4 * unit)
        // The neck and the shoulders
        head = head.union(Path(box(6.6, 10.6, 2.8, 1.6)))
        head = head.union(Path(roundedRect: box(3.8, 12.0, 8.4, 1.8), cornerRadius: 0.9 * unit))
        head = head.subtracting(Path(roundedRect: box(4.2, 5.0, 7.6, 3.4), cornerRadius: 1.7 * unit))
        for pupil in [box(5.5, 5.9, 1.6, 1.6), box(8.9, 5.9, 1.6, 1.6)] {
            head = head.union(Path(ellipseIn: pupil))
        }
        return head
    }
}
