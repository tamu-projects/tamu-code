import SwiftUI
import TamuCore

/// The strip at the bottom: the branch and the folder on the left; on the right, for a text file, where the
/// cursor is and how the file is written (indentation, encoding, line ending, language)
struct StatusBar: View {
    let workspace: Workspace
    @Environment(\.theme) private var theme

    var body: some View {
        let language = workspace.language
        HStack(spacing: 0) {
            if let branch = workspace.git.currentBranch {
                if let root = workspace.rootURL {
                    BranchMenu(workspace: workspace, current: branch, root: root)
                } else {
                    BranchName(name: branch).statusItem()
                }
            }
            Text(workspace.rootURL?.lastPathComponent ?? L10n.string(.noFolderOpened, language)).statusItem()
            Spacer(minLength: 0)
            if let document = workspace.shownTab?.document, document.content == .text {
                HStack(spacing: 0) {
                    Button { workspace.perform(.goToLine) } label: {
                        Text(String(format: L10n.string(.lineColumn, language), document.cursorLine, document.cursorColumn))
                            .statusItem()
                    }
                    .help(workspace.tooltip(.goToLine))
                    Text(document.indentUnit == "\t"
                        ? L10n.string(.tabIndent, language)
                        : String(format: L10n.string(.spaces, language), document.indentUnit.count)).statusItem()
                    encodingMenu(document, language)
                    lineEndingMenu(document, language)
                    Text(document.language.name).statusItem()
                    Text("\(Int(workspace.settings.editorFontSize)) pt").statusItem()
                }
                // In a narrow window the names of the branch and of the folder are cut, not these
                .layoutPriority(1)
            }
        }
        .lineLimit(1)
        .buttonStyle(.plain)
        .font(Theme.Fonts.small)
        .foregroundStyle(theme.textMuted)
        // The first item begins where the content of the sidebar above it does
        .padding(.horizontal, theme.islandGap + Theme.Metrics.contentInset - Theme.Metrics.statusItemPadding)
        .frame(height: Theme.Metrics.statusBarHeight)
        .background(theme.statusBar)
    }

    private func encodingMenu(_ document: Document, _ language: AppLanguage) -> some View {
        Menu {
            Section(L10n.string(.saveWithEncoding, language)) {
                ForEach(TextEncoding.allCases, id: \.self) { encoding in
                    Button(encoding.displayName) { document.encoding = encoding }
                }
            }
            // Reading the file again would drop unsaved edits, so the document refuses while there are any
            Section(L10n.string(.reopenWithEncoding, language)) {
                ForEach(TextEncoding.allCases, id: \.self) { encoding in
                    Button(encoding.displayName) { document.reopen(with: encoding) }.disabled(document.isDirty)
                }
            }
        } label: {
            Text(document.encoding.displayName).statusItem()
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func lineEndingMenu(_ document: Document, _ language: AppLanguage) -> some View {
        Menu {
            Section(L10n.string(.lineEndingMenu, language)) {
                ForEach(LineEnding.allCases, id: \.self) { ending in
                    Button(ending.displayName) { document.lineEnding = ending }
                }
            }
        } label: {
            Text(document.lineEnding.displayName).statusItem()
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

private extension View {
    /// An item of the bar with its room on both sides, as high as the bar: all of that takes the click
    func statusItem() -> some View {
        padding(.horizontal, Theme.Metrics.statusItemPadding)
            .frame(height: Theme.Metrics.statusBarHeight)
            .contentShape(Rectangle())
    }
}

private struct BranchName: View {
    let name: String

    var body: some View {
        HStack(spacing: Theme.Metrics.rowSpacing) {
            GitGraph().frame(width: 12, height: 12)
            Text(name).truncationMode(.middle)
        }
    }
}

/// The branch that is checked out; a click lists the others, and choosing one switches to it
/// (`Workspace.switchBranch`). The list is what the last look at the repository found: git is not asked when
/// the menu opens. Every item carries the folder the bar was drawn for.
/// A view of its own: the bar is drawn again whenever the cursor moves, and the list of the branches is not
/// to be gone through each time.
private struct BranchMenu: View {
    let workspace: Workspace
    let current: String
    let root: URL

    var body: some View {
        let language = workspace.language
        let branches = workspace.git.branches
        Menu {
            Section(L10n.string(.branches, language)) {
                ForEach(branches.filter { !$0.isRemote }) { branch in
                    Toggle(branch.name, isOn: Binding(get: { branch.isCurrent },
                                                      set: { _ in workspace.switchBranch(branch, drawnFor: root) }))
                }
            }
            let remote = branches.filter(\.isRemote)
            if !remote.isEmpty {
                Section(L10n.string(.remoteBranches, language)) {
                    ForEach(remote) { branch in
                        Button(branch.name) { workspace.switchBranch(branch, drawnFor: root) }
                    }
                }
            }
        } label: {
            BranchName(name: current).statusItem()
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .disabled(workspace.isSwitchingBranch)
    }
}
