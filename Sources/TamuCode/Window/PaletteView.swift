import SwiftUI
import TamuCore

/// Quick Open, the command palette and "go to line": one input field with the rows it found below it.
/// The model decides what a Return or a click may do; see `PaletteModel` and docs/hardening-scope.md.
struct PaletteView: View {
    let workspace: Workspace
    @Environment(\.theme) private var theme

    var body: some View {
        let palette = workspace.palette
        let language = workspace.language
        @Bindable var bindable = palette
        VStack(spacing: 0) {
            FocusableTextField(text: $bindable.query, placeholder: L10n.string(.quickOpenPlaceholder, language),
                               fontSize: 14, wantsFocus: true, onCommand: { command in
                switch command {
                case .up: palette.moveSelection(-1)
                case .down: palette.moveSelection(1)
                case .submit: palette.accept()
                case .cancel: palette.dismiss()
                }
                return true
            })
            .frame(height: 18)
            .padding(Theme.Metrics.contentInset - Theme.Metrics.listInset)
            .background(RoundedRectangle(cornerRadius: theme.paletteFieldCorner).fill(theme.field))
            .overlay(RoundedRectangle(cornerRadius: theme.paletteFieldCorner).stroke(theme.accent, lineWidth: 1))
            .padding(Theme.Metrics.listInset)

            content(palette, language)
        }
        .frame(width: Theme.Metrics.paletteWidth)
        .floatingPanel(theme, cornerRadius: theme.paletteCorner)
    }

    @ViewBuilder
    private func content(_ palette: PaletteModel, _ language: AppLanguage) -> some View {
        switch palette.mode {
        case .goToLine:
            if let lines = workspace.shownTab?.document?.lineIndex.count, workspace.shownTab?.showsEditor == true {
                hint(String(format: L10n.string(.goToLinePrompt, language), lines))
            } else {
                hint(L10n.string(.noFileSelected, language))
            }
        case .files, .commands:
            if palette.isIndexing {
                hint(L10n.string(.indexing, language))
            } else if palette.items.isEmpty {
                hint(L10n.string(palette.mode == .files ? .noMatchingFiles : .noMatchingCommands, language))
            } else {
                let items = palette.items
                let shown = Self.window(count: items.count, selection: palette.selection, limit: Theme.Metrics.paletteRows)
                let selected = items.indices.contains(palette.selection) ? items[palette.selection] : nil
                let root = palette.itemsRoot
                VStack(spacing: 0) {
                    // A row holds its item, never a row number: after the list shrinks, a row that looks up
                    // its number is evaluated once more with the old one (this crashed the previous app).
                    // The click hands back the item and the folder the row was drawn for.
                    ForEach(items[shown].map(Row.init)) { row in
                        PaletteRow(item: row.item, selected: row.item == selected, workspace: workspace)
                            .onTapGesture { palette.accept(row.item, drawnFor: root) }
                    }
                }
                .padding(.bottom, Theme.Metrics.listInset)
            }
            // Also with "no matches": the file that is looked for may be beyond the limit of the list
            if palette.mode == .files, palette.isTruncated, !palette.isIndexing {
                hint(String(format: L10n.string(.quickOpenTruncated, language),
                            FileIndex.limit.formatted(.number.locale(Locale(identifier: "en_US")))))
            }
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(Theme.Fonts.small)
            .foregroundStyle(theme.textMuted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Metrics.contentInset)
            .padding(.bottom, 10)
    }

    /// The rows that are drawn: at most `limit` of them, placed so that the selected one is among them
    static func window(count: Int, selection: Int, limit: Int) -> Range<Int> {
        guard count > limit else { return 0..<max(count, 0) }
        let start = min(max(selection - limit / 2, 0), count - limit)
        return start..<(start + limit)
    }

    /// Identifies a row by what it shows
    private struct Row: Identifiable {
        let item: PaletteItem

        var id: String {
            switch item {
            case .file(let path, _): "file:" + path
            case .command(let id): "command:" + id.rawValue
            }
        }
    }
}

private struct PaletteRow: View {
    let item: PaletteItem
    let selected: Bool
    let workspace: Workspace
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            switch item {
            case .file(let path, let positions):
                let name = (path as NSString).lastPathComponent
                let folder = (path as NSString).deletingLastPathComponent
                // The positions count UTF-16 units from the start of the path
                let nameStart = (path as NSString).length - (name as NSString).length
                Image(systemName: "doc").font(Theme.Fonts.caption).foregroundStyle(theme.textMuted)
                Text(highlighted(name, positions.map { $0 - nameStart })).lineLimit(1)
                Text(folder).font(Theme.Fonts.caption).foregroundStyle(theme.textMuted).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 0)
            case .command(let id):
                Text(L10n.title(id, workspace.language)).lineLimit(1)
                Spacer(minLength: 8)
                if let binding = workspace.keyBindings.binding(for: id) {
                    Text(binding.display).font(Theme.Fonts.code).foregroundStyle(theme.textMuted)
                }
            }
        }
        .padding(.horizontal, Theme.Metrics.contentInset)
        .frame(height: Theme.Metrics.paletteRowHeight)
        .rowMark(selected ? theme.paletteSelection : .clear)
    }

    private func highlighted(_ text: String, _ positions: [Int]) -> AttributedString {
        var result = AttributedString(text)
        let length = (text as NSString).length
        for position in positions where position >= 0 && position < length {
            if let range = Range(NSRange(location: position, length: 1), in: result) {
                result[range].foregroundColor = theme.accent
                result[range].font = Theme.Fonts.body.bold()
            }
        }
        return result
    }
}
