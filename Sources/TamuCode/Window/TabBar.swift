import SwiftUI
import TamuCore

/// The open tabs in a row, and to their right the buttons for what is shown: they switch the active tab between editor
/// and preview, or lead from the diff to its file.
///
/// What moves here (the mark of the shown tab sliding to another tab, tabs making room, a tab coming or going)
/// is animated inside this view only, by value (`TabRow`). The workspace's changes are not wrapped in an
/// animation: that would also animate the editor and the viewers changing places below.
struct TabBar: View {
    let workspace: Workspace
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The mark of the shown tab is one shape that travels between the tabs
    @Namespace private var mark

    var body: some View {
        // Tabs of files with the same name also show the folder they are in
        let sameName = Dictionary(workspace.tabs.map { ($0.name, 1) }, uniquingKeysWith: +)
        let motion = reduceMotion ? nil : Theme.Motion.tab
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                let reveal = {
                    if workspace.showsDiff { proxy.scrollTo(DiffTabItem.scrollID) }
                    if let id = workspace.shownTab?.id { proxy.scrollTo(id) }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    TabRow(items: { workspace.tabs }, shown: workspace.shownTab?.id,
                           hasTrailing: workspace.diff.target != nil,
                           show: { workspace.activate($0) }, move: { workspace.move($0, toPlaceOf: $1) },
                           moved: { withAnimation(motion, reveal) }) { tab, lifted in
                        TabItem(tab: tab, workspace: workspace, folder: folder(of: tab, sameName), lifted: lifted,
                                mark: lifted ? nil : mark)
                    } trailing: {
                        // The diff opened from a git panel, after the files. It is not one of the tabs:
                        // there is one at most, and it shows whichever diff was asked for last.
                        if let target = workspace.diff.target {
                            DiffTabItem(target: target, workspace: workspace, mark: mark)
                                .id(DiffTabItem.scrollID)
                                .transition(.opacity.combined(with: .scale(scale: 0.9)))
                        }
                    }
                }
                // The row begins at its left end, at launch and whenever another project is shown
                .onAppear(perform: reveal)
                .onChange(of: workspace.shownTab?.id) { withAnimation(motion, reveal) }
                .onChange(of: workspace.showsDiff) { withAnimation(motion, reveal) }
                // Less room, as when the sidebar comes back: the tab must not be left behind the edge. Asked of the
                // scroll view: `onGeometryChange` tells the width at the end of the slide when that begins, and then
                // the tab is still in sight.
                .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.width } action: { _, _ in reveal() }
            }
            if let tab = workspace.shownTab, tab.canPreview {
                PreviewButtons(tab: tab, workspace: workspace).modifier(StripEnd())
            } else if workspace.showsDiff, let target = workspace.diff.target, target.file.status != .deleted {
                OpenFileButton(workspace: workspace).modifier(StripEnd())
            }
        }
        .frame(height: Theme.Metrics.barHeight)
        .background(theme.tabStrip)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.border).frame(height: 1) }
    }

    private func folder(of tab: Tab, _ sameName: [String: Int]) -> String? {
        sameName[tab.name, default: 0] > 1 ? tab.url.deletingLastPathComponent().lastPathComponent : nil
    }
}

private struct TabItem: View {
    let tab: Tab
    let workspace: Workspace
    let folder: String?
    /// The tab is being dragged to another place
    let lifted: Bool
    let mark: Namespace.ID?
    @State private var hovered = false
    @Environment(\.theme) private var theme

    var body: some View {
        let shown = workspace.shownTab === tab
        HStack(spacing: 5) {
            FileIcon(name: tab.name, path: tab.url.path)
            Text(tab.name).lineLimit(1)
                .foregroundStyle(shown ? theme.text : theme.textMuted)
            if let folder {
                Text(folder).lineLimit(1).font(Theme.Fonts.caption).foregroundStyle(theme.textMuted)
            }
            TabCloseButton(dirty: tab.isDirty, tabHovered: hovered, visible: shown || hovered || tab.isDirty) {
                workspace.close(tab)
            }
            .help(workspace.tooltip(.closeTab))
        }
        .modifier(TabChrome(shown: shown, hovered: hovered, lifted: lifted, mark: mark))
        .onTapGesture { workspace.activate(tab) }
        .onHover { hovered = $0 }
        .contextMenu {
            Button(L10n.title(.closeTab, workspace.language)) { workspace.close(tab) }
            Button(L10n.title(.closeAllTabs, workspace.language)) { workspace.closeAll() }
            Divider()
            Button(L10n.string(.openInDefaultApp, workspace.language)) { workspace.openInDefaultApp(tab) }
        }
        .help(tab.url.path + (key.map { " (\($0.display))" } ?? ""))
    }

    /// The number key that leads here
    private var key: KeyBinding? {
        workspace.tabs.firstIndex { $0 === tab }.flatMap { workspace.keyBindings.tabKey(.file($0)) }
    }
}

/// The tab of the diff: the file's name and where the change is from (a commit's short hash, or the work tree)
private struct DiffTabItem: View {
    static let scrollID = "diff"

    let target: DiffModel.Target
    let workspace: Workspace
    let mark: Namespace.ID
    @State private var hovered = false
    @Environment(\.theme) private var theme

    var body: some View {
        let shown = workspace.showsDiff
        HStack(spacing: 5) {
            Image(systemName: "plus.forwardslash.minus").foregroundStyle(theme.textMuted).frame(width: 16, height: 16)
            Text(target.file.name).lineLimit(1)
                .foregroundStyle(shown ? theme.text : theme.textMuted)
            Text(origin).lineLimit(1).font(Theme.Fonts.caption).foregroundStyle(theme.textMuted)
            TabCloseButton(dirty: false, tabHovered: hovered, visible: true) { workspace.closeDiff() }
                .help(workspace.tooltip(.closeTab))
        }
        .modifier(TabChrome(shown: shown, hovered: hovered, lifted: false, mark: mark))
        .onTapGesture { workspace.activateDiff() }
        .onHover { hovered = $0 }
        .help(target.file.path)
    }

    private var origin: String {
        switch target.source {
        case .workTree: L10n.string(.changes, workspace.language)
        case .commit(let hash, _): String(hash.prefix(7))
        }
    }
}

/// The right end of the strip, which stays where it is while the tabs are scrolled
private struct StripEnd: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, Theme.Metrics.listInset)
            .frame(height: Theme.Metrics.barHeight)
            .overlay(alignment: .leading) { Rectangle().fill(theme.border).frame(width: 1) }
    }
}

/// From the diff to the file it is about
private struct OpenFileButton: View {
    let workspace: Workspace
    @Environment(\.theme) private var theme

    var body: some View {
        Button { workspace.openFileOfDiff() } label: {
            Label(L10n.string(.openChangedFile, workspace.language), systemImage: "doc.text")
                .font(Theme.Fonts.small)
                .fixedSize()
                .padding(.horizontal, Theme.Metrics.listInset)
                .frame(height: Theme.Metrics.tabHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.textMuted)
    }
}

/// For a text file that has a preview: show the preview instead of the editor, or next to it
private struct PreviewButtons: View {
    let tab: Tab
    let workspace: Workspace
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 2) {
            button(.togglePreview, icon: "eye", on: tab.mode == .preview)
            button(.toggleSplitPreview, icon: "rectangle.split.2x1", on: tab.mode == .split)
        }
    }

    private func button(_ id: CommandID, icon: String, on: Bool) -> some View {
        Button { workspace.perform(id) } label: {
            Image(systemName: icon)
                .font(Theme.Fonts.small)
                .frame(width: 28, height: Theme.Metrics.tabHeight)
                .background(RoundedRectangle(cornerRadius: Theme.Metrics.rowCorner, style: .continuous)
                    .fill(on ? theme.rowSelection : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(on ? theme.text : theme.textMuted)
        .help(workspace.tooltip(id))
    }
}
