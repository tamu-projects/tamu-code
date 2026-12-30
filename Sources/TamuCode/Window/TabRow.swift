import SwiftUI

private let rowSpace = "tabs"

/// Tabs in a row that can be dragged to other places in it: the files of a project (`TabBar`), and the projects
/// of the window (`ProjectTabs`). What a tab looks like and what moving one means is up to those.
struct TabRow<Item: Identifiable, Label: View, Trailing: View>: View {
    /// The tabs in their order. Asked again whenever the pointer moves in a drag: by then the order can be
    /// another one than when the row was drawn.
    let items: () -> [Item]
    /// The tab that carries the mark; the mark slides when it is another one
    let shown: Item.ID?
    /// Something comes after the tabs, which is not one of them
    var hasTrailing = false
    /// The room before the first tab and after the last
    var padding = Theme.Metrics.tabRowPadding
    /// Taking hold of a tab shows it, as pressing it does
    let show: (Item) -> Void
    /// Moves the first tab to the place of the second
    let move: (Item, Item) -> Void
    /// The dragged tab was put down, maybe where it is partly out of sight
    let moved: () -> Void
    /// For tabs that can be dragged out of the row. nil for those that stay in it.
    var tear: TabTear<Item>?
    /// A tab; true for the copy that is drawn at the pointer while the tab is dragged
    @ViewBuilder let tab: (Item, Bool) -> Label
    @ViewBuilder let trailing: () -> Trailing

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How wide each tab is, for working out where the tabs are in the row
    @State private var widths: [Item.ID: CGFloat] = [:]
    /// The tab that is being dragged, how far from its left edge it was taken, and where the pointer is
    @State private var dragged: Item.ID?
    @State private var grab: CGFloat = 0
    @State private var pointer: CGFloat = 0
    /// A tab is held by the pointer: from the first movement of a drag until the tab is put down
    @State private var held = false
    /// The held tab was dragged out of the row, and is drawn by whoever takes it there (`tear`)
    @State private var isOut = false
    /// Counts the drags, so that the end of one does not put down the tab of the next
    @State private var dragCount = 0
    /// True while a drag is under way; it falls back by itself when the drag is cancelled (the app is left)
    @GestureState private var dragging = false

    var body: some View {
        let items = items()
        let motion = reduceMotion ? nil : Theme.Motion.tab
        HStack(spacing: Theme.Metrics.tabSpacing) {
            ForEach(items) { item in
                tab(item, false)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths[item.id] = $0 }
                    // While it is dragged, the tab in the row only keeps its place: what is seen is the copy over
                    // the row (below). The row moves its tabs with a spring, and a tab that the row moves cannot
                    // stay under the pointer at the same time: it jumped by a place at every swap.
                    .opacity(dragged == item.id ? 0 : 1)
                    .contentShape(Rectangle())
                    .id(item.id)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    .gesture(reorder(item))
            }
            trailing()
        }
        .coordinateSpace(.named(rowSpace))
        .padding(.horizontal, padding)
        .animation(motion, value: items.map(\.id))
        .animation(motion, value: shown)
        .animation(motion, value: hasTrailing)
        // The dragged tab, drawn over the row at the pointer. It is not one of the row's views and comes after the
        // row's animations, so nothing the row does to its tabs reaches it.
        .overlay(alignment: .topLeading) {
            if let item = items.first(where: { $0.id == dragged }) {
                tab(item, true)
                    .fixedSize()
                    .offset(x: pointer - grab + padding)
                    .opacity(isOut ? 0 : 1)
                    .allowsHitTesting(false)
            }
        }
        .onChange(of: items.map(\.id)) { _, ids in widths = widths.filter { ids.contains($0.key) } }
        // A drag that was cancelled never reports its end: the tab is put down here all the same
        .onChange(of: dragging) { _, now in if !now { putDown() } }
    }

    /// The dragged tab travels to the place the row has for it, and then the tab in the row shows again
    private func putDown() {
        // Called by the end of the drag and by its cancellation; the second call finds nothing held
        guard held, let id = dragged else { return }
        held = false
        if isOut {
            // Given up out there: it is back in the row
            isOut = false
            tear?.givenUp()
        }
        moved()
        let count = dragCount
        guard !reduceMotion, let slot = slots(of: items()).first(where: { $0.id == id }) else {
            dragged = nil
            return
        }
        withAnimation(Theme.Motion.tab) {
            pointer = slot.extent.lowerBound + grab
        } completion: {
            if dragCount == count { dragged = nil }
        }
    }

    /// Where each tab is in the row, from the order of the tabs and their widths. Worked out rather than
    /// measured: right after a move the measured places are still those from before it.
    private func slots(of items: [Item]) -> [(id: Item.ID, extent: ClosedRange<CGFloat>)] {
        TabDrag.slots(of: items.map(\.id), widths: widths, spacing: Theme.Metrics.tabSpacing)
    }

    /// Dragging a tab along the row moves it: it takes the place of each tab whose middle the pointer passes.
    private func reorder(_ item: Item) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(rowSpace))
            .updating($dragging) { _, dragging, _ in dragging = true }
            .onChanged { value in
                let items = items()
                let row = slots(of: items)
                if !held {
                    held = true
                    grab = value.startLocation.x - (row.first { $0.id == item.id }?.extent.lowerBound ?? 0)
                    dragged = item.id
                    dragCount += 1
                    show(item)
                }
                pointer = value.location.x
                isOut = tear?.held(item, value.location.y) ?? false
                guard !isOut, let id = TabDrag.target(at: value.location.x, dragging: item.id, in: row),
                      let target = items.first(where: { $0.id == id }) else { return }
                move(item, target)
            }
            .onEnded { value in
                // The pointer can have gone on since the last move that was reported
                if held { isOut = tear?.held(item, value.location.y) ?? false }
                guard held, isOut else { return putDown() }
                held = false
                isOut = false
                dragged = nil
                tear?.dropped(item)
            }
    }
}

/// What becomes of a tab that is dragged out of its row
struct TabTear<Item> {
    /// The tab is held, with the pointer at this height in the row's coordinates. True when it is out of the row.
    let held: (Item, CGFloat) -> Bool
    /// It was let go of out there
    let dropped: (Item) -> Void
    /// The drag was given up while the tab was out there
    let givenUp: () -> Void
}

/// Where a dragged tab goes
enum TabDrag {
    /// Where the tabs are in the row, left to right, from their order and widths (a tab that was not measured
    /// yet counts as having no width)
    static func slots<ID: Hashable>(of ids: [ID], widths: [ID: CGFloat],
                                    spacing: CGFloat) -> [(id: ID, extent: ClosedRange<CGFloat>)] {
        var x: CGFloat = 0
        return ids.map { id in
            let width = widths[id] ?? 0
            defer { x += width + spacing }
            return (id: id, extent: x...(x + width))
        }
    }

    /// The tab whose place the dragged one takes when the pointer is at `x`: the farthest tab whose middle the
    /// pointer has passed, on either side. nil while the dragged tab stays where it is. Asking for the middle,
    /// not the edge, keeps a narrow tab from swapping back and forth with a wide neighbor.
    static func target<ID: Equatable>(at x: CGFloat, dragging: ID,
                                      in row: [(id: ID, extent: ClosedRange<CGFloat>)]) -> ID? {
        guard let from = row.firstIndex(where: { $0.id == dragging }) else { return nil }
        func middle(_ index: Int) -> CGFloat { (row[index].extent.lowerBound + row[index].extent.upperBound) / 2 }
        if let right = row.indices.last(where: { $0 > from && x > middle($0) }) { return row[right].id }
        if let left = row.indices.first(where: { $0 < from && x < middle($0) }) { return row[left].id }
        return nil
    }
}

/// What a file's tab has around its content: its size, and behind it the mark of the shown tab or, under the
/// pointer, a lighter one
struct TabChrome: ViewModifier {
    let shown: Bool
    let hovered: Bool
    /// The tab is being dragged
    let lifted: Bool
    /// nil for the copy of a dragged tab: the mark stays with the tab in the row
    let mark: Namespace.ID?
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Metrics.tabCorner, style: .continuous)
        content
            .font(Theme.Fonts.small)
            // The icon begins as far inside the strip as text does in the sidebar
            .padding(.leading, Theme.Metrics.contentInset - Theme.Metrics.tabRowPadding)
            // As much as there is above and below the button at the end
            .padding(.trailing, 4)
            .frame(height: Theme.Metrics.tabHeight)
            .background {
                if shown {
                    let plate = shape.fill(theme.tabPlate)
                        .overlay(shape.strokeBorder(theme.border.opacity(0.7), lineWidth: 0.5))
                        .shadow(color: .black.opacity(lifted ? 0.28 : 0.1), radius: lifted ? 6 : 1, y: lifted ? 2 : 0.5)
                    if let mark { plate.matchedGeometryEffect(id: "shown", in: mark) } else { plate }
                } else if hovered {
                    shape.fill(theme.tabHover)
                }
            }
            .contentShape(shape)
            .animation(Theme.Motion.hover, value: hovered)
    }
}

/// The button that closes a tab. An unsaved tab shows a dot there until the pointer is over the tab.
struct TabCloseButton: View {
    let dirty: Bool
    let tabHovered: Bool
    let visible: Bool
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.theme) private var theme

    var body: some View {
        let dot = dirty && !tabHovered
        Button(action: action) {
            Image(systemName: dot ? "circle.fill" : "xmark")
                .font(.system(size: dot ? 7 : 8, weight: .bold))
                .frame(width: 16, height: 16)
                .background(Circle().fill(hovered && !dot ? theme.tabHover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.textMuted)
        .opacity(visible ? 1 : 0)
        .onHover { hovered = $0 }
    }
}
