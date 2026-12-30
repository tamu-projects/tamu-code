import Foundation
import Testing
import TamuCore

private func c(_ h: String, _ parents: String...) -> Commit {
    Commit(hash: h, parents: parents, author: "", date: .now, refs: [], subject: h)
}

@Suite struct GraphLayoutTests {
    @Test func linearHistoryStaysInLaneZero() {
        let rows = GraphLayout.compute([c("c", "b"), c("b", "a"), c("a")])
        #expect(rows.map(\.column) == [0, 0, 0])
        #expect(rows.allSatisfy { $0.laneCount == 1 })
    }

    @Test func mergeOpensAndClosesSecondLane() {
        // m = merge(b, x); both x and b branch off a
        let rows = GraphLayout.compute([c("m", "b", "x"), c("x", "a"), c("b", "a"), c("a")])
        #expect(rows[0].lower.map(\.to) == [0, 1])
        #expect(rows[1].column == 1)
        #expect(rows[2].column == 0)
        #expect(rows[3].column == 0)
        // b pulls a onto its own lane, so x's lane closes into lane 0 on b's row and only one lane reaches a
        #expect(rows[2].upper.contains { $0.from == 1 && $0.to == 0 && !$0.endsAtNode })
        #expect(rows[3].laneCount == 1)
    }
}
