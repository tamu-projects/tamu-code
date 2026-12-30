import SwiftUI
import TamuCore

/// The menu bar. The commands are placed here by hand; their titles come from `L10n` and their shortcuts from
/// the key bindings. The shortcuts shown here are for display, the keys themselves are handled by
/// `ShortcutDispatcher`.
struct AppCommands: Commands {
    let windows: Windows

    private func title(_ key: L10nKey) -> String { L10n.string(key, windows.current.workspace.language) }

    private func items(_ ids: CommandID...) -> some View {
        ForEach(ids) { CommandItem(id: $0, windows: windows) }
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            items(.openFolder, .quickOpen)
            Divider()
            items(.reopenClosedTab)
        }
        CommandGroup(replacing: .saveItem) {
            items(.save, .saveAll)
            Divider()
            items(.closeTab, .closeAllTabs, .closeProject)
        }
        CommandGroup(replacing: .textEditing) {
            items(.find, .replace, .findNext, .findPrevious, .useSelectionForFind)
        }
        CommandMenu(title(.menuSelection)) {
            items(.selectLine)
            Divider()
            items(.moveLineUp, .moveLineDown, .duplicateLine, .deleteLine, .insertLineBelow, .insertLineAbove)
            Divider()
            items(.indentLines, .outdentLines, .toggleComment)
        }
        CommandGroup(replacing: .sidebar) {
            items(.commandPalette)
            Divider()
            items(.toggleSidebar, .showExplorer, .showSearch, .showSourceControl, .showCommitGraph, .refreshGit)
            Divider()
            items(.togglePreview, .toggleSplitPreview, .togglePreviewScripts)
            Divider()
            items(.toggleLineWrap)
            Divider()
            items(.fold, .unfold, .foldAll, .unfoldAll)
            Divider()
            items(.zoomIn, .zoomOut, .resetZoom)
        }
        CommandMenu(title(.menuGo)) {
            items(.goToLine, .jumpToBracket)
            Divider()
            items(.nextTab, .previousTab)
            Divider()
            items(.nextProject, .previousProject)
        }
    }
}

private struct CommandItem: View {
    let id: CommandID
    let windows: Windows

    var body: some View {
        // Asked here, not handed over: the item is about whichever project is in front in the current window
        let workspace = windows.current.workspace
        Button(L10n.title(id, workspace.language)) { workspace.perform(id) }
            .keyboardShortcut(workspace.keyBindings.binding(for: id)?.shortcut)
            .disabled(!workspace.isEnabled(id))
    }
}
