import SwiftUI
import TamuCore

/// The search panel: the query and its options, a line that says how it went, and the matches by file
struct SearchPanel: View {
    let workspace: Workspace
    @Environment(\.theme) private var theme

    var body: some View {
        let language = workspace.language
        if let root = workspace.rootURL {
            let search = workspace.search
            VStack(alignment: .leading, spacing: 0) {
                queryField(search, language)
                summary(search, language)
                    .padding(.horizontal, Theme.Metrics.contentInset)
                    .padding(.vertical, Theme.Metrics.listInset)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(search.results) { file in
                            fileHeader(file)
                            ForEach(file.hits) { hit in
                                HitRow(file: file, hit: hit, root: root, workspace: workspace)
                            }
                        }
                    }
                    .padding(.bottom, Theme.Metrics.listInset)
                }
            }
            .font(Theme.Fonts.small)
        } else {
            Text(L10n.string(.noFolderOpened, language))
                .foregroundStyle(theme.textMuted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func queryField(_ search: SearchModel, _ language: AppLanguage) -> some View {
        @Bindable var search = search
        return HStack(spacing: 2) {
            FocusableTextField(text: $search.query, placeholder: L10n.string(.searchPlaceholder, language),
                               fontSize: 12, wantsFocus: search.focusRequested,
                               onFocus: { search.focusTaken() }) { command in
                guard command == .submit else { return false }
                search.schedule(delay: .zero) // Return: do not wait for the typing to pause
                return true
            }
            .frame(height: 16)
            option("Aa", L10n.string(.matchCase, language), $search.options.caseSensitive)
            option("ab", L10n.string(.matchWholeWord, language), $search.options.wholeWord, underlined: true)
            option(".*", L10n.string(.useRegex, language), $search.options.regex)
        }
        // What is typed begins where the text below the field does
        .padding(.leading, Theme.Metrics.contentInset - Theme.Metrics.listInset)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: Theme.Metrics.rowCorner).fill(theme.field))
        .overlay(RoundedRectangle(cornerRadius: Theme.Metrics.rowCorner).strokeBorder(theme.border))
        .padding([.horizontal, .top], Theme.Metrics.listInset)
    }

    private func option(_ label: String, _ help: String, _ value: Binding<Bool>, underlined: Bool = false) -> some View {
        Button { value.wrappedValue.toggle() } label: {
            Text(label)
                .underline(underlined)
                .font(Theme.Fonts.code.weight(.semibold))
                .frame(width: 22, height: 18)
                .background(RoundedRectangle(cornerRadius: 3).fill(value.wrappedValue ? theme.accent.opacity(0.5) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    @ViewBuilder
    private func summary(_ search: SearchModel, _ language: AppLanguage) -> some View {
        Group {
            if search.isSearching {
                Text(L10n.string(.searching, language))
            } else if !search.query.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    if search.results.isEmpty {
                        Text(L10n.string(.noResults, language))
                    } else {
                        Text(String(format: L10n.string(.resultsSummary, language), search.hitCount, search.results.count))
                        if search.truncated {
                            Text(String(format: L10n.string(.resultsTruncated, language), ProjectSearch.maxHits))
                        }
                    }
                    // Said apart from "no results": the match may be in a file that was not read
                    if search.skippedLargeFiles > 0 {
                        Text(String(format: L10n.string(.largeFilesSkipped, language), search.skippedLargeFiles,
                                    ProjectSearch.maxFileSize / (1024 * 1024)))
                    }
                }
            }
        }
        .font(Theme.Fonts.caption)
        .foregroundStyle(theme.textMuted)
    }

    private func fileHeader(_ file: FileHits) -> some View {
        let name = (file.path as NSString).lastPathComponent
        let folder = (file.path as NSString).deletingLastPathComponent
        return HStack(spacing: Theme.Metrics.rowSpacing) {
            Image(systemName: "doc").font(.system(size: 10)).foregroundStyle(theme.textMuted)
                .frame(width: HitRow.iconWidth)
            Text(name).fontWeight(.medium).lineLimit(1)
            Text(folder).font(Theme.Fonts.caption).foregroundStyle(theme.textMuted).lineLimit(1).truncationMode(.head)
            Spacer(minLength: 4)
            Text("\(file.hits.count)")
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(theme.rowSelection))
        }
        .padding(.horizontal, Theme.Metrics.contentInset)
        .frame(height: Theme.Metrics.rowHeight)
    }
}

/// One matching line. A click opens the file at the match.
private struct HitRow: View {
    let file: FileHits
    let hit: SearchHit
    /// The folder the results were shown for
    let root: URL
    let workspace: Workspace
    @Environment(\.theme) private var theme
    /// The icon in the row of the file. The lines begin under the file's name.
    static let iconWidth: CGFloat = 12

    var body: some View {
        let tab = workspace.shownTab
        let active = tab?.location.relativePath == file.path && tab?.document?.cursorLine == hit.line
        Text(preview)
            .lineLimit(1)
            .padding(.leading, Theme.Metrics.contentInset + Self.iconWidth + Theme.Metrics.rowSpacing)
            .padding(.trailing, Theme.Metrics.contentInset)
            .frame(maxWidth: .infinity, minHeight: Theme.Metrics.rowHeight, alignment: .leading)
            .rowMark(active ? theme.rowSelection : .clear)
            .onTapGesture {
                // A row drawn for another folder is not acted on: the same relative path is another file there
                guard workspace.rootURL == root else { return }
                workspace.open(root.appendingPathComponent(file.path), line: hit.line, column: hit.column, length: hit.length)
            }
    }

    private var preview: AttributedString {
        var text = AttributedString(hit.preview)
        for range in hit.previewRanges {
            if let range = Range(range, in: text) { text[range].backgroundColor = theme.searchMatch }
        }
        return text
    }
}
