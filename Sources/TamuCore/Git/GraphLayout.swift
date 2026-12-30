import Foundation

/// Drawing data for one row of the commit graph.
/// Lines are drawn in two segments: top edge → middle (the node) → bottom edge.
package struct GraphRow: Sendable {
    package struct Edge: Sendable {
        package let from: Int   // lane the line starts on
        package let to: Int     // lane the line ends on
        package let lane: Int   // lane that decides the color
        package var endsAtNode = false // true: top edge → node center / false: passes through from top edge to bottom edge
    }
    package let column: Int        // lane of the node
    package let upper: [Edge]      // lines from the top edge, ending at the middle or passing through to the bottom edge
    package let lower: [Edge]      // lines from the middle to the bottom edge (towards the parents)
    package let laneCount: Int
}

/// Computes lane assignments from a list of commits in `--topo-order`.
/// The lanes are an array holding the hash of the commit expected next on each lane; a free lane is nil.
package enum GraphLayout {
    package static func compute(_ commits: [Commit]) -> [GraphRow] {
        var lanes: [String?] = []
        var rows: [GraphRow] = []
        rows.reserveCapacity(commits.count)

        for c in commits {
            let waiting = lanes.indices.filter { lanes[$0] == c.hash }
            let col: Int
            if let first = waiting.first {
                col = first
            } else if let free = lanes.firstIndex(where: { $0 == nil }) {
                col = free
            } else {
                lanes.append(nil)
                col = lanes.count - 1
            }
            let before = lanes

            for i in waiting { lanes[i] = nil }
            // Place the parents: the first parent stays on the same lane, the others go to an existing or a free lane
            var parentLanes: [Int] = []
            for (n, p) in c.parents.enumerated() {
                if let existing = lanes.firstIndex(where: { $0 == p }) {
                    if n == 0 && col < existing {
                        // Pull the first parent to the left (this commit's lane) and merge the lane on the right into it
                        lanes[existing] = nil
                        lanes[col] = p
                        parentLanes.append(col)
                    } else {
                        parentLanes.append(existing)
                    }
                } else if n == 0 {
                    lanes[col] = p
                    parentLanes.append(col)
                } else if let free = lanes.firstIndex(where: { $0 == nil }) {
                    lanes[free] = p
                    parentLanes.append(free)
                } else {
                    lanes.append(p)
                    parentLanes.append(lanes.count - 1)
                }
            }
            while lanes.last == .some(nil) { lanes.removeLast() }

            var upper: [GraphRow.Edge] = []
            for (i, h) in before.enumerated() {
                guard let h else { continue }
                if h == c.hash {
                    upper.append(.init(from: i, to: col, lane: i, endsAtNode: true))
                } else if let j = lanes.firstIndex(where: { $0 == h }) {
                    upper.append(.init(from: i, to: j, lane: i)) // lane passing through
                }
            }
            let lower = parentLanes.map { GraphRow.Edge(from: col, to: $0, lane: $0) }

            rows.append(GraphRow(column: col, upper: upper, lower: lower,
                                 laneCount: max(before.count, lanes.count, col + 1)))
        }
        return rows
    }
}
