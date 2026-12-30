import SwiftUI
import TamuCore

/// The diff of one file in the main area: removed and added lines one below the other, with the line numbers
/// of both versions. Read-only. Long lines wrap.
struct DiffView: View {
    let workspace: Workspace
    @Environment(\.theme) private var theme

    var body: some View {
        let language = workspace.language
        Group {
            switch workspace.diff.state {
            case .loading: notice(L10n.string(.loading, language))
            case .failed: notice(L10n.string(.diffFailed, language))
            case .loaded(let diff):
                if diff.lines.isEmpty {
                    notice(L10n.string(.diffEmpty, language))
                } else {
                    lines(diff, language)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.content)
    }

    private func lines(_ diff: GitChanges.Diff, _ language: AppLanguage) -> some View {
        let font = Theme.Fonts.diff(size: workspace.settings.editorFontSize)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                // The lines of a loaded diff never change, so a row can be told by its place
                ForEach(diff.lines.indices, id: \.self) { index in
                    DiffRow(line: diff.lines[index], font: font)
                }
                if diff.truncated {
                    Text(L10n.string(.diffTruncated, language))
                        .font(Theme.Fonts.small)
                        .foregroundStyle(theme.textMuted)
                        .padding(Theme.Metrics.contentInset)
                }
            }
            // The first line stands where the editor's does
            .padding(.vertical, Theme.Metrics.listInset)
        }
    }

    private func notice(_ text: String) -> some View {
        Text(text).foregroundStyle(theme.textMuted)
    }
}

private struct DiffRow: View {
    let line: DiffLine
    let font: Font
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            number(line.oldNumber)
            number(line.newNumber)
            Text(marker).frame(width: 18)
            // An empty line still takes the height of one
            Text(line.text.isEmpty ? " " : line.text)
                .foregroundStyle(muted ? theme.textMuted : theme.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(font)
        .padding(.vertical, 1)
        .padding(.trailing, 8)
        .background(background)
    }

    private func number(_ value: Int?) -> some View {
        Text(value.map(String.init) ?? "")
            .foregroundStyle(theme.textMuted)
            .frame(width: Theme.Metrics.diffNumberWidth, alignment: .trailing)
    }

    private var muted: Bool { line.kind == .hunk || line.kind == .note }

    private var marker: String {
        switch line.kind {
        case .added: "+"
        case .removed: "-"
        default: ""
        }
    }

    private var background: Color {
        switch line.kind {
        case .added: theme.diffAdded
        case .removed: theme.diffRemoved
        case .hunk: theme.bar
        case .context, .note: .clear
        }
    }
}
