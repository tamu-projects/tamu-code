import SwiftUI
import TamuCore

/// The sidebar: a switch at the top picks which of the panels (files, search, changes, commits) shows below it
struct Sidebar: View {
    let workspace: Workspace
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            PanelSwitch(workspace: workspace)
            switch workspace.panel {
            case .explorer: ExplorerPanel(workspace: workspace)
            case .search: SearchPanel(workspace: workspace)
            case .git: ChangesPanel(workspace: workspace)
            case .graph: GitGraphPanel(workspace: workspace)
            }
        }
        .background(theme.sidebarSurface)
    }
}

private struct PanelSwitch: View {
    let workspace: Workspace
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            button(.explorer, command: .showExplorer) { Image(systemName: "folder") }
            button(.search, command: .showSearch) { Image(systemName: "magnifyingglass") }
            button(.git, command: .showSourceControl, count: workspace.git.changes.count) {
                GitGraph().frame(width: 15, height: 15)
            }
            button(.graph, command: .showCommitGraph) { CommitLog().frame(width: 15, height: 15) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Metrics.listInset)
        .frame(height: Theme.Metrics.barHeight)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.border).frame(height: 1) }
    }

    /// One panel's icon. Its tooltip is the command that shows the panel, with the shortcut. `count` is
    /// written on the icon's corner when it is not zero (the files that differ from the last commit, the same
    /// number as the panel's "Changes"); it lies over the icon and does not change the button's size.
    private func button(_ panel: SidePanel, command: CommandID, count: Int = 0,
                        @ViewBuilder icon: () -> some View) -> some View {
        let selected = workspace.panel == panel
        let counted = count > 0 ? " — " + String(format: L10n.string(.changedFilesCount, workspace.language), count) : ""
        return Button { select(panel) } label: {
            icon()
                .font(.system(size: 14, weight: selected ? .semibold : .regular))
                .frame(width: 34, height: Theme.Metrics.tabHeight)
                .background(RoundedRectangle(cornerRadius: Theme.Metrics.rowCorner, style: .continuous)
                    .fill(selected ? theme.rowSelection : .clear))
                .overlay(alignment: .topTrailing) {
                    if count > 0 { CountBadge(count: count).offset(x: 3, y: -3) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(selected ? theme.text : theme.textMuted)
        .help(workspace.tooltip(command) + counted)
        .accessibilityLabel(L10n.title(command, workspace.language) + counted)
    }

    private func select(_ panel: SidePanel) {
        // Through the command where there is one to run: "search in files" also takes over the selected text
        if panel == .search, workspace.canPerform(.showSearch) {
            workspace.perform(.showSearch)
        } else {
            workspace.panel = panel
        }
    }
}

/// A small number on the corner of an icon. Numbers past `CountBadge.most` are written as "99+".
struct CountBadge: View {
    let count: Int
    @Environment(\.theme) private var theme
    static let most = 99

    static func text(_ count: Int) -> String { count > most ? "\(most)+" : String(count) }

    var body: some View {
        Text(Self.text(count))
            .font(Theme.Fonts.badge)
            .monospacedDigit()
            .foregroundStyle(theme.badgeText)
            .padding(.horizontal, 3.5)
            .frame(minWidth: Theme.Metrics.badgeHeight, minHeight: Theme.Metrics.badgeHeight)
            .background(Capsule().fill(theme.accent))
            .fixedSize()
    }
}

/// The files of the open folder, or a way to open one
struct ExplorerPanel: View {
    let workspace: Workspace
    @Environment(\.theme) private var theme

    var body: some View {
        if workspace.fileTree != nil {
            FileTree(workspace: workspace)
        } else {
            VStack(spacing: 12) {
                Text(L10n.string(.noFolderOpened, workspace.language)).foregroundStyle(theme.textMuted)
                Button(L10n.string(.openFolder, workspace.language)) { workspace.perform(.openFolder) }
                    .help(workspace.tooltip(.openFolder))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
