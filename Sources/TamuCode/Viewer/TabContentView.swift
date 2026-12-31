import SwiftUI
import TamuCore

/// What a tab shows: the editor, the viewer, or both side by side. The window puts this where the active
/// tab's content goes; it knows nothing about the rest of the window.
struct TabContentView: View {
    let tab: Tab
    let context: WindowContext
    @Environment(\.theme) private var theme

    var body: some View {
        let workspace = context.workspace
        // The two halves keep their places in the view tree, so switching between "preview" and "side by side"
        // does not rebuild the viewer
        HStack(spacing: 0) {
            if let document = tab.document, tab.mode != .preview || !tab.showsViewer {
                if document.content == .text {
                    EditorView(tab: tab, document: document,
                               appearance: theme.editor(fontSize: workspace.settings.editorFontSize,
                                                        indentGuides: workspace.settings.indentGuides),
                               blameIn: workspace.settings.lineBlame ? workspace.language : nil,
                               wraps: workspace.wrapsLines(in: tab),
                               window: context)
                } else {
                    Text(L10n.string(Self.problem(document.content), workspace.language))
                        .foregroundStyle(theme.textMuted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            if tab.showsViewer {
                if tab.mode == .split { Divider() }
                VStack(spacing: 0) {
                    if workspace.offersScriptButton(for: tab) { scriptBar(workspace) }
                    ViewerView(tab: tab, revision: tab.preview?.revision ?? tab.fileRevision, language: workspace.language,
                               policy: workspace.webPreviewPolicy(for: tab), mermaid: workspace.settings.mermaidFile,
                               window: context)
                }
            }
        }
    }

    /// Says whether the preview's scripts run, with the button that changes it
    private func scriptBar(_ workspace: Workspace) -> some View {
        HStack {
            Text(L10n.string(tab.scriptsAllowed ? .scriptsOn : .scriptsOff, workspace.language))
                .foregroundStyle(theme.textMuted)
            Spacer()
            Button(L10n.string(tab.scriptsAllowed ? .stopScripts : .allowScripts, workspace.language)) {
                workspace.perform(.togglePreviewScripts)
            }
        }
        .font(Theme.Fonts.small)
        .controlSize(.small)
        .padding(.horizontal, Theme.Metrics.contentInset)
        .frame(height: Theme.Metrics.barHeight)
        .background(theme.bar)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.border).frame(height: 1) }
    }

    /// Why a document has no text to edit
    private static func problem(_ content: DocumentFile.Content) -> L10nKey {
        switch content {
        case .binary: .binaryFile
        case .tooLarge: .fileTooLarge
        default: .unreadableFile
        }
    }
}
