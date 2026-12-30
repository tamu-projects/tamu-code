import Foundation
import Testing
@testable import TamuCode

@Suite struct TabDragTests {
    /// Three tabs: a narrow one, a wide one, a narrow one
    private let row: [(id: String, extent: ClosedRange<CGFloat>)] = [
        (id: "a", extent: 0...50), (id: "b", extent: 50...200), (id: "c", extent: 200...250),
    ]

    @Test func aTabTakesThePlaceOfTheOneWhoseMiddleThePointerPassed() {
        #expect(TabDrag.target(at: 60, dragging: "a", in: row) == nil) // over b, but not past its middle
        #expect(TabDrag.target(at: 126, dragging: "a", in: row) == "b")
        #expect(TabDrag.target(at: 240, dragging: "a", in: row) == "c") // past both: the farthest
        #expect(TabDrag.target(at: 190, dragging: "c", in: row) == nil)
        #expect(TabDrag.target(at: 120, dragging: "c", in: row) == "b")
        #expect(TabDrag.target(at: -30, dragging: "c", in: row) == "a")
        #expect(TabDrag.target(at: 125, dragging: "b", in: row) == nil)
    }

    /// The whole of a drag, as the tab bar does it: at every position of the pointer the places are worked out
    /// from the order as it is by then, and a move takes the tab to the place of its target
    private func drag(_ id: String, in start: [String], widths: [String: CGFloat], along positions: [CGFloat]) -> [[String]] {
        var order = start
        var orders: [[String]] = []
        for x in positions {
            let row = TabDrag.slots(of: order, widths: widths, spacing: 2)
            guard let target = TabDrag.target(at: x, dragging: id, in: row),
                  let from = order.firstIndex(of: id), let to = order.firstIndex(of: target) else { continue }
            order.remove(at: from)
            order.insert(id, at: to)
            orders.append(order)
        }
        return orders
    }

    @Test func thePlacesFollowTheOrderAndTheWidths() {
        let row = TabDrag.slots(of: ["a", "b", "c"], widths: ["a": 50, "b": 150], spacing: 2)
        #expect(row.map(\.id) == ["a", "b", "c"])
        #expect(row.map(\.extent) == [0...50, 52...202, 204...204])
    }

    /// Dragged from one end to the other in steps of a point, a tab changes places with each of the others
    /// once and never goes back: no swap is decided twice, whatever the widths
    @Test func draggedAcrossTheRowATabSwapsOnceWithEachNeighbor() {
        let widths: [String: CGFloat] = ["a": 40, "b": 180, "c": 60, "d": 120]
        let right = stride(from: CGFloat(20), through: 420, by: 1).map { $0 }
        #expect(drag("a", in: ["a", "b", "c", "d"], widths: widths, along: right)
            == [["b", "a", "c", "d"], ["b", "c", "a", "d"], ["b", "c", "d", "a"]])
        #expect(drag("a", in: ["b", "c", "d", "a"], widths: widths, along: right.reversed())
            == [["b", "c", "a", "d"], ["b", "a", "c", "d"], ["a", "b", "c", "d"]])
        // A wide tab over narrow ones
        #expect(drag("b", in: ["b", "a", "c", "d"], widths: widths, along: right)
            == [["a", "b", "c", "d"], ["a", "c", "b", "d"], ["a", "c", "d", "b"]])
    }

    /// The pointer trembling around the point of a swap does not swap the tabs back and forth
    @Test func aPointerThatWaversAtASwapSwapsOnce() {
        let widths: [String: CGFloat] = ["a": 40, "b": 180]
        // The middle of "b" is at 132: the pointer crosses it and wavers by a few points
        let wavering: [CGFloat] = [130, 133, 131, 134, 129, 133, 131]
        #expect(drag("a", in: ["a", "b"], widths: widths, along: wavering) == [["b", "a"]])
    }

    @Test func aTabThatIsNotInTheRowGoesNowhere() {
        #expect(TabDrag.target(at: 100, dragging: "x", in: row) == nil)
        #expect(TabDrag.target(at: 100, dragging: "a", in: []) == nil)
    }
}
