import SwiftUI
import TamuCore

/// The source control panel: the files that differ from the last commit. A click on one shows its diff in the main area.
struct ChangesPanel: View {
    let workspace: Workspace
    @Environment(\.theme) private var theme

    var body: some View {
        let language = workspace.language, git = workspace.git, top = git.topLevel
        GitPanel(workspace: workspace, title: L10n.string(.sourceControl, language)) { _ in
            Text("\(L10n.string(.changes, language))  \(git.changes.count)")
                .font(Theme.Fonts.caption.weight(.semibold))
                .foregroundStyle(theme.textMuted)
                .padding(.leading, Theme.Metrics.contentInset)
                .frame(maxWidth: .infinity, minHeight: Theme.Metrics.sectionHeight, alignment: .leading)
            if git.changes.isEmpty { GitNote(text: L10n.string(.noChanges, language)) }
            ForEach(git.changes, id: \.self) { file in
                ChangeRow(file: file, top: top, workspace: workspace, selected: workspace.showsDiff(of: file, from: .workTree)) {
                    Color.clear.frame(width: Theme.Metrics.contentInset - Theme.Metrics.rowSpacing)
                }
                .onTapGesture { workspace.showDiff(of: file, from: .workTree, below: top) }
            }
        }
    }
}

/// The commit graph. A selected commit lists the files it changed under its row, and a click on one of them shows its
/// diff. The data comes from `GitGraphModel` and the lanes from `GraphLayout`; this only draws.
struct GitGraphPanel: View {
    let workspace: Workspace
    @Environment(\.theme) private var theme

    var body: some View {
        let language = workspace.language, git = workspace.git, top = git.topLevel
        GitPanel(workspace: workspace, title: L10n.string(.commitGraph, language)) { root in
            // The graph is first read when the panel is shown, which takes a moment in a long history
            if !git.graphWasRead { GitNote(text: L10n.string(.loading, language)) }
            ForEach(git.entries) { entry in
                let selected = git.selectedHash == entry.commit.hash
                CommitRow(commit: entry.commit, row: entry.row, selected: selected)
                    .onTapGesture { git.select(entry.commit) }
                    .contextMenu { CommitMenu(commit: entry.commit, root: root, workspace: workspace) }
                if selected, let source = git.selectedSource {
                    if let files = git.selectedFiles {
                        // The rows carry the file and the commit themselves, and the repository they were drawn for
                        ForEach(files, id: \.self) { file in
                            ChangeRow(file: file, top: top, workspace: workspace, selected: workspace.showsDiff(of: file, from: source)) {
                                GraphGap(row: entry.row, theme: theme)
                            }
                            .onTapGesture { workspace.showDiff(of: file, from: source, below: top) }
                        }
                    } else {
                        HStack(spacing: Theme.Metrics.rowSpacing) {
                            GraphGap(row: entry.row, theme: theme)
                            Text(L10n.string(.loading, language)).foregroundStyle(theme.textMuted)
                        }
                        .frame(height: Theme.Metrics.rowHeight)
                    }
                }
            }
        }
    }
}

private extension Workspace {
    /// The diff of this file from this source is what the main area shows
    func showsDiff(of file: ChangedFile, from source: GitChanges.Source) -> Bool {
        guard showsDiff, let target = diff.target else { return false }
        return target.file == file && target.source == source
    }
}

/// What the two git panels have in common: the title, with a button that looks at the repository again, and below it
/// the rows, or why there are none. `rows` are for the folder they are given.
private struct GitPanel<Rows: View>: View {
    let workspace: Workspace
    let title: String
    @ViewBuilder let rows: (URL) -> Rows
    @Environment(\.theme) private var theme
    /// No more settings of a repository than this are named
    private static var reasonLimit: Int { 6 }

    var body: some View {
        let language = workspace.language
        let git = workspace.git
        VStack(alignment: .leading, spacing: 0) {
            header
            if let root = workspace.rootURL {
                if !git.gitAvailable {
                    gitMissing(language)
                } else if let question = git.question {
                    askForGit(question, language)
                } else if git.isUnreadable {
                    notice(L10n.string(.gitUnreadable, language))
                } else if !git.isRepository {
                    // Until the first look has finished, nobody knows whether it is one
                    notice(L10n.string(git.graphWasRead ? .notARepository : .loading, language))
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) { rows(root) }
                            .padding(.bottom, Theme.Metrics.listInset)
                    }
                }
            } else {
                notice(L10n.string(.noFolderOpened, language))
            }
        }
        .font(Theme.Fonts.small)
    }

    private var header: some View {
        HStack {
            Text(title)
                .font(Theme.Fonts.caption.weight(.semibold))
                .foregroundStyle(theme.textMuted)
            Spacer()
            Button { workspace.perform(.refreshGit) } label: {
                Image(systemName: "arrow.clockwise").frame(width: 20, height: 20, alignment: .trailing).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(theme.textMuted)
            .help(workspace.tooltip(.refreshGit))
        }
        .padding(.horizontal, Theme.Metrics.contentInset)
        .frame(height: Theme.Metrics.sectionHeight)
    }

    /// Git was not found. Nothing that needs it works until it is installed; "check again" looks for it anew.
    private func gitMissing(_ language: AppLanguage) -> some View {
        VStack(spacing: 10) {
            Text(L10n.string(.gitMissing, language)).font(Theme.Fonts.body.weight(.semibold))
            Text(L10n.string(.gitMissingDetail, language))
                .foregroundStyle(theme.textMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text("xcode-select --install").font(Theme.Fonts.code).textSelection(.enabled)
            Button(L10n.string(.checkAgain, language)) { workspace.perform(.refreshGit) }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// git was not run here, because the repository has something of its own that it could run. The names were written
    /// by whoever made the repository: they are shown as they are, each cut to one line.
    private func askForGit(_ question: GitPermissions.Question, _ language: AppLanguage) -> some View {
        // Longer than a small window is high
        ScrollView {
            VStack(spacing: 10) {
                Text(L10n.string(.gitAskTitle, language)).font(Theme.Fonts.body.weight(.semibold))
                    .multilineTextAlignment(.center)
                Text(verbatim: (question.directory as NSString).abbreviatingWithTildeInPath)
                    .font(Theme.Fonts.code)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(Text(verbatim: question.directory))
                Text(L10n.string(question.reasons.isEmpty ? .gitAskAlways : .gitAskUnusual, language))
                    .foregroundStyle(theme.textMuted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if !question.reasons.isEmpty {
                    VStack(spacing: 2) {
                        ForEach(question.reasons.prefix(Self.reasonLimit), id: \.self) { reason in
                            Text(verbatim: reason).lineLimit(1).truncationMode(.middle).help(Text(verbatim: reason))
                        }
                        if question.reasons.count > Self.reasonLimit {
                            Text(verbatim: "+\(question.reasons.count - Self.reasonLimit)")
                        }
                    }
                    .font(Theme.Fonts.code)
                }
                Text(L10n.string(.gitAskAdvice, language))
                    .foregroundStyle(theme.textMuted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L10n.string(.allowGit, language)) { workspace.allowGit(question) }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, Theme.Metrics.listInset)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
    }

    private func notice(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(theme.textMuted)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A line in the place of rows
private struct GitNote: View {
    let text: String
    @Environment(\.theme) private var theme

    var body: some View {
        Text(text)
            .foregroundStyle(theme.textMuted)
            .padding(.leading, Theme.Metrics.contentInset)
            .frame(height: Theme.Metrics.rowHeight)
    }
}

/// One changed file: its icon, its name, the folder it is in, and a letter for what happened to it.
/// `leading` is what stands before the icon: an indent, or the lanes of the graph passing by. While the pointer is on it,
/// it has a button that opens the file itself.
private struct ChangeRow<Leading: View>: View {
    let file: ChangedFile
    /// The top folder of the repository the row was drawn for, which the file's path begins from
    let top: URL?
    let workspace: Workspace
    let selected: Bool
    @ViewBuilder let leading: Leading
    @State private var hovered = false
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: Theme.Metrics.rowSpacing) {
            leading
            FileIcon(name: file.name, path: (top?.path ?? "") + "/" + file.path)
            Text(file.name)
                .lineLimit(1)
                .strikethrough(file.status == .deleted)
                .layoutPriority(1)
            Text(file.folder)
                .font(Theme.Fonts.caption)
                .foregroundStyle(theme.textMuted)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 4)
            if hovered, file.status != .deleted {
                Button { workspace.openChangedFile(file, below: top) } label: {
                    Image(systemName: "doc.text").frame(height: Theme.Metrics.rowHeight).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.textMuted)
                .help(L10n.string(.openChangedFile, workspace.language))
            }
            Text(file.status.letter)
                .font(Theme.Fonts.change)
                .foregroundStyle(theme.change(file.status))
                .fixedSize()
        }
        .padding(.trailing, Theme.Metrics.contentInset)
        .frame(height: Theme.Metrics.rowHeight)
        .rowMark(selected ? theme.rowSelection : .clear)
        .onHover { hovered = $0 }
        .help(file.path)
    }
}

/// What can be done with a commit, on a secondary click: its hash and message copied, the branches that have
/// it and its tags named in full (the row cuts a long name; a click copies one), and a switch to a branch that
/// points at it. Made from what the graph already has: git is not asked while the menu is built. The switch
/// carries the folder the row was drawn for.
private struct CommitMenu: View {
    let commit: Commit
    let root: URL
    let workspace: Workspace
    /// No more branches than this are named
    private static let limit = 20

    var body: some View {
        let language = workspace.language
        Button(L10n.string(.copyCommitHash, language)) { copy(commit.hash) }
        Button(L10n.string(.copyShortHash, language)) { copy(commit.shortHash) }
        // The first line of the message: the list holds no more of it
        Button(L10n.string(.copyCommitSubject, language)) { copy(commit.subject) }
        let branches = Commit.branches(containing: commit.hash, in: workspace.git.entries.map(\.commit))
        if !branches.isEmpty {
            Section(L10n.string(.branchesWithCommit, language)) {
                ForEach(branches.prefix(Self.limit), id: \.self) { name in Button(name) { copy(name) } }
            }
        }
        let labels = commit.labels
        let tags = labels.filter(\.isTag)
        if !tags.isEmpty {
            Section(L10n.string(.tags, language)) {
                ForEach(tags, id: \.name) { tag in Button(tag.name) { copy(tag.name) } }
            }
        }
        let targets = workspace.git.branches.filter { branch in
            !branch.isCurrent && labels.contains { !$0.isTag && $0.name == branch.name }
        }
        if !targets.isEmpty {
            Divider()
            ForEach(targets) { branch in
                // With its remote: two of them can have a branch of that name here
                Button(String(format: L10n.string(.switchToBranch, language), branch.name)) {
                    workspace.switchBranch(branch, drawnFor: root)
                }
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private struct CommitRow: View {
    let commit: Commit
    let row: GraphRow
    let selected: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: Theme.Metrics.rowSpacing) {
            GraphCell(row: row, theme: theme)
                .frame(width: row.graphWidth, height: Theme.Metrics.commitRowHeight)
            ForEach(commit.refs, id: \.self) { ref in
                Text(ref.replacingOccurrences(of: "HEAD -> ", with: "⦿ "))
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .background(RoundedRectangle(cornerRadius: 3).fill(theme.lane(row.column).opacity(0.25)))
                    // As wide as the name needs, but a long branch name is cut so that the subject keeps some room
                    .frame(maxWidth: 100, alignment: .leading)
                    .fixedSize()
            }
            Text(commit.subject).lineLimit(1)
            Spacer(minLength: 4)
            Text(commit.shortHash).font(Theme.Fonts.code).foregroundStyle(theme.textMuted).fixedSize()
        }
        .padding(.trailing, Theme.Metrics.contentInset)
        .frame(height: Theme.Metrics.commitRowHeight)
        .rowMark(selected ? theme.rowSelection : .clear)
        .help("\(commit.author) — \(commit.date.formatted(date: .abbreviated, time: .shortened))")
    }
}

private extension GraphRow {
    /// The width the lanes of this row take, up to the right side of a dot in the last one
    var graphWidth: CGFloat { x(max(laneCount, 1) - 1) + Theme.Metrics.nodeRadius }

    /// The middle of a lane. The dots of the first one begin where the text of the panel does.
    func x(_ lane: Int) -> CGFloat {
        Theme.Metrics.contentInset + Theme.Metrics.nodeRadius + CGFloat(lane) * Theme.Metrics.laneWidth
    }
}

/// The lane lines and the node of one row, drawn on a canvas (one view per row, however many lanes there are)
private struct GraphCell: View {
    let row: GraphRow
    let theme: Theme

    var body: some View {
        Canvas { context, size in
            let height = size.height, middle = size.height / 2
            func curve(from start: CGPoint, to end: CGPoint) -> Path {
                var path = Path()
                path.move(to: start)
                let span = end.y - start.y
                path.addCurve(to: end,
                              control1: CGPoint(x: start.x, y: start.y + span * 0.6),
                              control2: CGPoint(x: end.x, y: start.y + span * 0.4))
                return path
            }
            // From the top edge: into the node, or past it to the bottom edge
            for edge in row.upper {
                let end = CGPoint(x: row.x(edge.to), y: edge.endsAtNode ? middle : height)
                context.stroke(curve(from: CGPoint(x: row.x(edge.from), y: 0), to: end),
                               with: .color(theme.lane(edge.lane)), lineWidth: 1.5)
            }
            // From the node down to the parents
            for edge in row.lower {
                context.stroke(curve(from: CGPoint(x: row.x(edge.from), y: middle), to: CGPoint(x: row.x(edge.to), y: height)),
                               with: .color(theme.lane(edge.lane)), lineWidth: 1.5)
            }
            let radius = Theme.Metrics.nodeRadius
            let node = CGRect(x: row.x(row.column) - radius, y: middle - radius, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: node), with: .color(theme.lane(row.column)))
        }
    }
}

/// The lanes that leave a commit's row at the bottom, drawn straight down: they pass by the rows of the
/// commit's files, so that the graph is not interrupted there
private struct GraphGap: View {
    let row: GraphRow
    let theme: Theme

    var body: some View {
        Canvas { context, size in
            for edge in row.lower + row.upper.filter({ !$0.endsAtNode }) {
                var path = Path()
                path.move(to: CGPoint(x: row.x(edge.to), y: 0))
                path.addLine(to: CGPoint(x: row.x(edge.to), y: size.height))
                context.stroke(path, with: .color(theme.lane(edge.lane)), lineWidth: 1.5)
            }
        }
        .frame(width: row.graphWidth, height: Theme.Metrics.rowHeight)
    }
}
