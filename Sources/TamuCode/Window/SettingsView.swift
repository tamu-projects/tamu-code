import SwiftUI
import TamuCore
import UniformTypeIdentifiers

/// The settings window: general settings, and the keyboard shortcuts
struct SettingsView: View {
    let context: AppContext

    var body: some View {
        let language = context.settings.language
        TabView {
            GeneralSettings(settings: context.settings, windows: context.windows)
                .tabItem { Label(L10n.string(.general, language), systemImage: "gearshape") }
            ShortcutSettings(store: context.keyBindings, recorder: context.recorder, language: language)
                .tabItem { Label(L10n.string(.keyboardShortcuts, language), systemImage: "keyboard") }
            IconSettings(icons: context.icons, language: language)
                .tabItem { Label(L10n.string(.icons, language), systemImage: "photo.on.rectangle") }
        }
        .frame(width: 620, height: 520)
        .preferredColorScheme(context.settings.appearance.colorScheme)
        .onDisappear { context.recorder.stop() }
    }
}

extension AppAppearance {
    /// nil follows the system
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var title: L10nKey {
        switch self {
        case .system: .themeSystem
        case .light: .themeLight
        case .dark: .themeDark
        }
    }
}

private struct GeneralSettings: View {
    let settings: AppSettings
    let windows: Windows
    @State private var isChoosingMermaid = false
    /// How often a file was chosen: the same one can be there again by then
    @State private var mermaidChoices = 0

    var body: some View {
        @Bindable var settings = settings
        let language = settings.language
        Form {
            Picker(L10n.string(.theme, language), selection: $settings.appearance) {
                ForEach(AppAppearance.allCases, id: \.self) { Text(L10n.string($0.title, language)).tag($0) }
            }
            Picker(L10n.string(.language, language), selection: $settings.language) {
                ForEach(AppLanguage.allCases) { Text($0.displayName).tag($0) }
            }
            Text(L10n.string(.languageHint, language))
                .font(Theme.Fonts.caption)
                .foregroundStyle(.secondary)
            Stepper(value: $settings.editorFontSize, in: AppSettings.fontSizeRange, step: 1) {
                Text("\(L10n.string(.fontSize, language)): \(Int(settings.editorFontSize)) pt")
            }
            Toggle(L10n.string(.indentGuides, language), isOn: $settings.indentGuides)
            Picker(L10n.string(.lineWrap, language), selection: $settings.lineWrap) {
                ForEach(LineWrap.allCases, id: \.self) { Text(L10n.string(title($0), language)).tag($0) }
            }
            Section(L10n.string(.projects, language)) {
                Toggle(L10n.string(.backgroundProjects, language), isOn: $settings.backgroundProjects)
                Text(L10n.string(.backgroundProjectsHint, language))
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(.secondary)
            }
            Section(L10n.string(.previews, language)) {
                Picker(L10n.string(.previewScripts, language), selection: $settings.previewScripts) {
                    ForEach(PreviewScripts.allCases, id: \.self) { Text(L10n.string(title($0), language)).tag($0) }
                }
                Toggle(L10n.string(.previewNetwork, language), isOn: $settings.previewAllowsNetwork)
                Text(L10n.string(.previewNetworkHint, language))
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(.secondary)
            }
            Section(L10n.string(.mermaid, language)) { mermaid(language) }
            Section(L10n.string(.gitSettings, language)) {
                Picker(L10n.string(.askBeforeGit, language), selection: $settings.askBeforeGit) {
                    ForEach(GitPermissions.Policy.allCases, id: \.self) { Text(L10n.string(title($0), language)).tag($0) }
                }
                Text(L10n.string(.askBeforeGitHint, language))
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(.secondary)
                LabeledContent(L10n.string(.allowedGit, language)) {
                    Button(L10n.string(.forgetAllowedGit, language)) { windows.forgetAllowedGit() }
                        .disabled(!windows.hasAllowedGit)
                }
                Toggle(L10n.string(.lineBlame, language), isOn: $settings.lineBlame)
                Toggle(L10n.string(.autoFetch, language), isOn: $settings.autoFetch)
                Text(L10n.string(.autoFetchHint, language))
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(.secondary)
            }
            // Where the settings are kept, for whoever wants to change them from outside the app
            if let path = settings.filePath {
                Section {
                    Text(String(format: L10n.string(settings.fileUnreadable ? .settingsFileUnreadable : .settingsFileHint, language),
                                (path as NSString).abbreviatingWithTildeInPath))
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(settings.fileUnreadable ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                        .textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
    }

    /// The user's copy of Mermaid: which file it is, and that it is gone if it is
    @ViewBuilder
    private func mermaid(_ language: AppLanguage) -> some View {
        HStack(spacing: 8) {
            Text(settings.mermaidScript.isEmpty ? L10n.string(.mermaidNone, language)
                : (settings.mermaidScript as NSString).abbreviatingWithTildeInPath)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.secondary)
            Spacer()
            Button(L10n.string(.mermaidChoose, language)) { isChoosingMermaid = true }
            if !settings.mermaidScript.isEmpty {
                Button(L10n.string(.iconRemove, language)) { settings.mermaidScript = "" }
            }
        }
        .fileImporter(isPresented: $isChoosingMermaid, allowedContentTypes: [.javaScript]) { result in
            if case .success(let url) = result {
                settings.mermaidScript = url.path
                mermaidChoices += 1
            }
        }
        .task(id: "\(mermaidChoices) \(settings.mermaidScript)") { settings.checkMermaid() }
        if settings.mermaidUnreadable {
            Text(L10n.string(.mermaidMissing, language)).font(Theme.Fonts.caption).foregroundStyle(.red)
        }
        Text(L10n.string(.mermaidHint, language))
            .font(Theme.Fonts.caption)
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
    }

    private func title(_ wrap: LineWrap) -> L10nKey {
        switch wrap {
        case .text: .lineWrapText
        case .always: .lineWrapAlways
        case .never: .lineWrapNever
        }
    }

    private func title(_ policy: GitPermissions.Policy) -> L10nKey {
        switch policy {
        case .unusual: .askBeforeGitUnusual
        case .always: .askBeforeGitAlways
        case .never: .askBeforeGitNever
        }
    }

    private func title(_ scripts: PreviewScripts) -> L10nKey {
        switch scripts {
        case .ask: .scriptsAsk
        case .always: .scriptsAlways
        case .never: .scriptsNever
        }
    }
}

/// The commands with their shortcuts. A click on a shortcut starts recording; the next key press replaces it.
struct ShortcutSettings: View {
    let store: KeyBindingStore
    let recorder: ShortcutRecorder
    let language: AppLanguage
    @State private var filter = ""

    var body: some View {
        let wanted = filter.trimmingCharacters(in: .whitespaces).lowercased()
        let visible = CommandID.allCases.filter { id in
            wanted.isEmpty
                || L10n.title(id, language).lowercased().contains(wanted)
                || L10n.title(id, .en).lowercased().contains(wanted)
                || store.binding(for: id)?.display.lowercased().contains(wanted) == true
        }
        VStack(alignment: .leading, spacing: 8) {
            TextField(L10n.string(.shortcutFilter, language), text: $filter)
                .textFieldStyle(.roundedBorder)
            Text(L10n.string(.recordHint, language)).font(Theme.Fonts.caption).foregroundStyle(.secondary)
            List {
                ForEach(Self.sections, id: \.title) { section in
                    let ids = visible.filter { $0.section == section.id }
                    if !ids.isEmpty {
                        Section(L10n.string(section.title, language)) {
                            ForEach(ids) { ShortcutRow(id: $0, store: store, recorder: recorder, language: language) }
                        }
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            HStack {
                Spacer()
                Button(L10n.string(.resetAll, language)) {
                    recorder.stop()
                    store.resetAll()
                }
            }
        }
        .padding(16)
    }

    private static let sections: [(id: CommandID.Section, title: L10nKey)] = [
        (.file, .menuFile), (.edit, .menuEdit), (.selection, .menuSelection), (.go, .menuGo), (.view, .menuView),
    ]
}

private struct ShortcutRow: View {
    let id: CommandID
    let store: KeyBindingStore
    let recorder: ShortcutRecorder
    let language: AppLanguage

    var body: some View {
        let recording = recorder.recording == id
        let conflicts = store.conflicts(for: id)
        HStack(spacing: 8) {
            Text(L10n.title(id, language))
            if !conflicts.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help(String(format: L10n.string(.conflictWith, language),
                                 conflicts.map { L10n.title($0, language) }.joined(separator: ", ")))
            }
            Spacer()
            Button {
                if recording { recorder.stop() } else { recorder.start(id) }
            } label: {
                Text(recording ? L10n.string(.pressKeys, language)
                    : store.binding(for: id)?.display ?? L10n.string(.notAssigned, language))
                    .font(recording ? Theme.Fonts.small : Theme.Fonts.code)
                    .frame(minWidth: 110)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 4)
                        .fill(recording ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.12)))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(recording ? Color.accentColor : .clear))
            }
            .buttonStyle(.plain)
            Button { store.reset(id) } label: { Image(systemName: "arrow.uturn.backward") }
                .buttonStyle(.plain)
                .opacity(store.isCustomized(id) ? 1 : 0)
                .disabled(!store.isCustomized(id))
                .help(L10n.string(.resetToDefault, language))
        }
    }
}
