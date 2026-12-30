import Foundation

/// Tells which end of the selection is the one that moves (the "head": where the cursor is, as opposed to the
/// anchor where the selection began). The text view does not say, so it is worked out from how the selection
/// changes from one notification to the next.
struct SelectionHead {
    private var anchor = 0
    private var last = NSRange(location: 0, length: 0)

    /// The offset of the head, given the selection as it is now. Call it for every change of the selection.
    mutating func follow(_ selection: NSRange) -> Int {
        defer { last = selection }
        let start = selection.location, end = NSMaxRange(selection)
        if selection.length == 0 {
            anchor = start
            return start
        }
        // One end is where the selection began: the other one moves (this also holds when the selection is
        // dragged across the anchor to its other side)
        if start == anchor { return end }
        if end == anchor { return start }
        // The anchor is not an end (a word selected by a double click is then extended to the left): the end
        // that stayed since the last change is the anchor
        if last.length > 0, end == NSMaxRange(last), start != last.location {
            anchor = end
            return start
        }
        // A selection made in one step (select all, a double click, a line command): the cursor is at its end
        anchor = start
        return end
    }
}
