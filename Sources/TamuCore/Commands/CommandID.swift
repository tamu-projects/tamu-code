/// Every command of the app. The keyboard shortcuts and the command palette are built from this one list; the
/// menus place the commands by hand (`AppCommands`, in the app target).
/// To add a command: add a case, choose its `section`, give it a default shortcut (`defaultBinding`, in the app
/// target) and a title in `L10n.commandTitles`, put it in a menu in `AppCommands`, then implement it where
/// commands are performed.
package enum CommandID: String, CaseIterable, Identifiable, Sendable {
    // File
    case openFolder, closeProject, quickOpen, save, saveAll, closeTab, closeAllTabs, reopenClosedTab
    // Edit (find)
    case find, replace, findNext, findPrevious, useSelectionForFind
    // Selection (line editing)
    case selectLine, moveLineUp, moveLineDown, duplicateLine, deleteLine
    case insertLineBelow, insertLineAbove, indentLines, outdentLines, toggleComment
    // Go
    case goToLine, jumpToBracket, nextTab, previousTab, nextProject, previousProject, commandPalette
    // View
    case toggleSidebar, showExplorer, showSearch, showSourceControl, showCommitGraph, refreshGit
    case togglePreview, toggleSplitPreview, togglePreviewScripts
    case toggleLineWrap, fold, unfold, foldAll, unfoldAll
    case zoomIn, zoomOut, resetZoom

    package var id: String { rawValue }

    /// The kind of command. `needsEditor` and `actsOnEditorFocus` start from it (a few commands are named there
    /// besides); it does not place commands in the menus.
    package enum Section: Sendable { case file, edit, selection, go, view }

    package var section: Section {
        switch self {
        case .openFolder, .closeProject, .quickOpen, .save, .saveAll, .closeTab, .closeAllTabs, .reopenClosedTab: .file
        case .find, .replace, .findNext, .findPrevious, .useSelectionForFind: .edit
        case .selectLine, .moveLineUp, .moveLineDown, .duplicateLine, .deleteLine,
             .insertLineBelow, .insertLineAbove, .indentLines, .outdentLines, .toggleComment: .selection
        case .goToLine, .jumpToBracket, .nextTab, .previousTab, .nextProject, .previousProject, .commandPalette: .go
        case .toggleSidebar, .showExplorer, .showSearch, .showSourceControl, .showCommitGraph, .refreshGit,
             .togglePreview, .toggleSplitPreview, .togglePreviewScripts,
             .toggleLineWrap, .fold, .unfold, .foldAll, .unfoldAll, .zoomIn, .zoomOut, .resetZoom: .view
        }
    }

    /// Commands that need an open text file
    package var needsEditor: Bool {
        switch self {
        case .goToLine, .jumpToBracket, .save, .toggleLineWrap, .fold, .unfold, .foldAll, .unfoldAll: true
        default: section == .edit || section == .selection
        }
    }

    /// Commands that change the text at the cursor. They run only while the editor has the focus and no IME
    /// composition is going on, so that typing into a search field never edits the document behind it.
    package var actsOnEditorFocus: Bool {
        section == .selection || self == .jumpToBracket
    }
}
