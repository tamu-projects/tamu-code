import SwiftUI
import TamuCore

/// A window of the app: the sidebar on the left, the tabs and the active tab's content on the right, the status
/// bar below. The views here only show the models and send commands to the workspace; they keep no state of
/// their own beyond what is purely visual (the sidebar's width, a hovered row).
struct MainWindow: View {
    let context: WindowContext
    @Environment(\.theme) private var theme

    var body: some View {
        // The project in front. What keeps something of its own for a project (the file tree, the search field,
        // the tabs that are being dragged) is made anew for another one, by its identity. The editor area is not:
        // the editor would leave the window with it, and lose the keyboard.
        let workspace = context.workspace, project = context.projects.front.id
        VStack(spacing: 0) {
            TitleBar(projects: context.projects, hasButtons: context.hasButtons)
            VStack(spacing: 0) {
                // The editor area keeps its place in the view tree whether the sidebar shows or not, so toggling
                // the sidebar does not take the editor out of the window (it would lose the keyboard)
                HStack(spacing: 0) {
                    SidebarColumn(projects: context.projects)
                    EditorArea(context: context)
                        .island(theme)
                }
                // The gap beside the islands. Above them the title bar has as much below what lies in it, and the
                // status bar below needs none.
                .padding(.horizontal, theme.islandGap)
                Rectangle().fill(theme.border).frame(height: theme.dividerWidth)
                StatusBar(workspace: workspace)
            }
            .frame(minHeight: Theme.Metrics.windowMinimum.height)
            // Not over the title bar: the command center stays in reach while the palette is open
            .overlay(alignment: .top) { PaletteLayer(workspace: workspace).id(project) }
        }
        // The window's own title bar is see-through and lies over the content (`TamuCodeApp`): the first row
        // goes under it
        .ignoresSafeArea(.container, edges: .top)
        .windowBackdrop(theme)
        .font(Theme.Fonts.body)
        .foregroundStyle(theme.text)
        .frame(minWidth: Theme.Metrics.windowMinimum.width)
        .preferredColorScheme(workspace.settings.appearance.colorScheme)
        .environment(\.icons, context.icons)
        .background(WindowHook { [context] window in context.attach(to: window) })
        .background(WindowColorSpace(wide: workspace.showsViewer))
        .navigationTitle(title(workspace))
    }

    private func title(_ workspace: Workspace) -> String {
        let shown = workspace.showsDiff ? workspace.diff.target?.file.name : workspace.activeTab?.name
        let parts = [shown, workspace.rootURL?.lastPathComponent].compactMap { $0 }
        return parts.isEmpty ? "Tamu Code" : parts.joined(separator: " — ")
    }
}

/// The row behind the window's buttons: the button for the sidebar, the projects, and the command center at the right
/// end. (The window keeps its title for the Window menu and Mission Control.)
///
/// A row of the window's content, not a toolbar: a toolbar with one button in it cost about 3 MB and 20 to
/// 35 ms of the launch (`docs/measurements.md`).
struct TitleBar: View {
    let projects: Projects
    /// Without the window's buttons (in full screen) the row begins at the edge
    let hasButtons: Bool
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            TitleBarButton(command: .toggleSidebar, icon: "sidebar.left", workspace: projects.workspace)
                .padding(.trailing, Theme.Metrics.titleBarSpacing)
            ProjectTabs(projects: projects)
            Spacer().frame(width: Theme.Metrics.titleBarFree)
            CommandCenter(workspace: projects.workspace)
        }
        .padding(.leading, hasButtons ? Theme.Metrics.windowButtonsWidth : Theme.Metrics.titleBarTrailing)
        .animation(reduceMotion ? nil : Theme.Motion.sidebar, value: hasButtons)
        .padding(.trailing, Theme.Metrics.titleBarTrailing)
        .frame(height: Theme.Metrics.titleBarHeight)
        // Takes no clicks, like the window's backdrop: the window is moved by what is free in the row
        .background(theme.titleBar.allowsHitTesting(false))
    }
}

/// The button in the title bar that looks like a search field: it opens the palette on the files of the
/// folder (`Workspace.toggleCommandCenter`)
struct CommandCenter: View {
    let workspace: Workspace
    @Environment(\.theme) private var theme

    var body: some View {
        let command = workspace.commandCenterCommand
        Button { workspace.toggleCommandCenter() } label: {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .medium))
                Text(L10n.string(.search, workspace.language)).lineLimit(1)
                Spacer(minLength: 0)
                if let binding = workspace.keyBindings.binding(for: command) {
                    Text(binding.display).font(Theme.Fonts.code).lineLimit(1)
                }
            }
            .font(Theme.Fonts.small)
            .foregroundStyle(theme.textMuted)
            .padding(.horizontal, 10)
            .frame(width: Theme.Metrics.commandCenterWidth, height: Theme.Metrics.titleBarItemHeight)
            .titleBarItem(theme)
        }
        .buttonStyle(.plain)
        .help(workspace.tooltip(command))
        .accessibilityLabel(L10n.title(command, workspace.language))
    }
}

/// The palette, over the top of the window while it is open. A click anywhere else closes it.
private struct PaletteLayer: View {
    let workspace: Workspace

    var body: some View {
        if workspace.palette.isPresented {
            ZStack(alignment: .topTrailing) {
                Color.black.opacity(0.001).onTapGesture { workspace.palette.dismiss() }
                // Right under the command center that opens it, and flush with its right end
                PaletteView(workspace: workspace)
                    .padding(.top, Theme.Metrics.paletteTop)
                    .padding(.trailing, Theme.Metrics.titleBarTrailing)
            }
        }
    }
}

/// The sidebar with its right edge, sliding out of the window's left side and back into it.
///
/// Only the room it takes is animated, by a value of this view (`share`): the sidebar itself keeps its width, and the
/// editor area fills what is left at every step, as when the edge is dragged. The workspace's change is not animated
/// (see `TabBar`).
private struct SidebarColumn: View {
    let projects: Projects
    @State private var width = Theme.Metrics.sidebarDefaultWidth
    /// How much of the sidebar is out, from 0 to 1
    @State private var share: CGFloat
    /// The sidebar is among the views: until it has slid in, and there again as the same one when it is called back
    /// on the way. With two of them, the one that goes would take the file tree's place from the one that comes.
    @State private var isThere: Bool
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Shown: Equatable {
        let project: Project.ID
        let isVisible: Bool
    }

    init(projects: Projects) {
        self.projects = projects
        let isVisible = projects.workspace.sidebarVisible
        _share = State(initialValue: isVisible ? 1 : 0)
        _isThere = State(initialValue: isVisible)
    }

    var body: some View {
        let workspace = projects.workspace, project = projects.front.id
        HStack(spacing: 0) {
            if isThere {
                Sidebar(workspace: workspace)
                    .id(project)
                    .frame(width: width)
                    .island(theme)
                SidebarEdge(width: $width)
            }
        }
        .frame(width: share * (width + theme.sidebarEdgeWidth), alignment: .trailing)
        .onChange(of: Shown(project: project, isVisible: workspace.sidebarVisible)) { old, new in
            // Another project has a sidebar of its own, out or not: nothing moves there
            slide(out: new.isVisible, animated: old.project == new.project && !reduceMotion)
        }
    }

    private func slide(out: Bool, animated: Bool) {
        if out { isThere = true }
        withAnimation(animated ? Theme.Motion.sidebar : nil) {
            share = out ? 1 : 0
        } completion: {
            // It may have been called back meanwhile
            if !projects.workspace.sidebarVisible { isThere = false }
        }
    }
}

/// The sidebar's right edge, which is dragged to change its width
private struct SidebarEdge: View {
    @Binding var width: CGFloat
    /// The width when the drag began
    @State private var origin: CGFloat?
    @Environment(\.theme) private var theme

    var body: some View {
        // Between two islands it is the gap; otherwise the sidebar's last points and the line that ends it
        (theme.islands ? Color.clear : theme.sidebar)
            .frame(width: theme.sidebarEdgeWidth)
            .overlay(alignment: .trailing) { Rectangle().fill(theme.border).frame(width: theme.dividerWidth) }
            .contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let from = origin ?? width
                    origin = from
                    let range = Theme.Metrics.sidebarWidth
                    width = min(max(from + drag.translation.width, range.lowerBound), range.upperBound)
                }
                .onEnded { _ in origin = nil })
    }
}

/// The tab bar, the notice about a change on disk, and what the active tab shows
struct EditorArea: View {
    let context: WindowContext
    @Environment(\.theme) private var theme

    var body: some View {
        let workspace = context.workspace
        VStack(spacing: 0) {
            TabBar(workspace: workspace).id(context.projects.front.id)
            if workspace.showsDiff {
                // In place of the tab's content, like a tab that has no editor: the editor leaves the window
                // and with it the keyboard, so nothing typed reaches the file behind the diff
                DiffView(workspace: workspace)
            } else if let tab = workspace.activeTab {
                if let document = tab.document, document.changedOnDisk || document.deletedOnDisk {
                    DiskBanner(tab: tab, document: document, workspace: workspace)
                }
                TabContentView(tab: tab, context: context)
            } else {
                Welcome(workspace: workspace)
            }
        }
        .background(theme.content)
    }
}

/// Says that the file changed or went away on disk while it has unsaved edits, and offers what can be done
private struct DiskBanner: View {
    let tab: Tab
    let document: Document
    let workspace: Workspace
    @Environment(\.theme) private var theme

    var body: some View {
        let language = workspace.language
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(theme.warning)
            Text(L10n.string(document.deletedOnDisk ? .deletedOnDisk : .changedOnDisk, language))
                .lineLimit(1)
            Spacer()
            if document.changedOnDisk {
                Button(L10n.string(.reload, language)) { workspace.reload(tab) }
                Button(L10n.string(.keepMine, language)) { document.keepMine() }
            }
        }
        .font(Theme.Fonts.small)
        .controlSize(.small)
        .padding(.horizontal, Theme.Metrics.contentInset)
        .frame(height: Theme.Metrics.barHeight)
        .background(theme.bar)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.border).frame(height: 1) }
    }
}

/// Shown while no tab is open: the keys that get one started
private struct Welcome: View {
    let workspace: Workspace
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 14) {
            row(.welcomeQuickOpen, .quickOpen)
            row(.welcomeCommandPalette, .commandPalette)
            row(.welcomeOpenFolder, .openFolder)
        }
        .foregroundStyle(theme.textMuted)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ label: L10nKey, _ id: CommandID) -> some View {
        HStack(spacing: 16) {
            Text(L10n.string(label, workspace.language)).frame(width: 200, alignment: .trailing)
            Text(workspace.keyBindings.binding(for: id)?.display ?? "")
                .font(Theme.Fonts.code)
                .frame(width: 100, alignment: .leading)
        }
    }
}

extension Workspace {
    /// A command's title with its shortcut, for a tooltip
    func tooltip(_ id: CommandID) -> String {
        let title = L10n.title(id, language)
        guard let binding = keyBindings.binding(for: id) else { return title }
        return "\(title) (\(binding.display))"
    }
}
