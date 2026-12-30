import Foundation
import Observation
import TamuCore

/// Whether the app is light or dark. The colors themselves are in `Theme`.
enum AppAppearance: String, CaseIterable, Sendable {
    /// Follows the system setting
    case system
    case light, dark
}

/// Which files have their long lines wrapped in the editor (a tab can be switched on its own besides)
enum LineWrap: String, CaseIterable, Sendable {
    /// Those that are read as prose: Markdown, and text of no known language
    case text
    case always, never
}

/// The user's settings.
///
/// The app keeps them in the settings file (`SettingsFile`: JSON that can also be changed from outside the
/// app; `reload` takes such a change in). Each setting is kept in one place: with a file, nothing but the
/// pinned system language goes to the user defaults. Without a file (the tests, and whatever draws the
/// window without the app) they are kept in the user defaults, as they were before there was a file.
@MainActor
@Observable
final class AppSettings {
    static let fontSizeRange: ClosedRange<Double> = 8...40
    static let defaultFontSize: Double = 13

    /// The names of the settings, in the file and in the user defaults
    enum Key {
        static let language = "language"
        static let appearance = "appearance"
        static let editorFontSize = "editorFontSize"
        static let previewScripts = "previewScripts"
        static let previewAllowsNetwork = "previewAllowsNetwork"
        static let mermaidScript = "mermaidScript"
        static let indentGuides = "indentGuides"
        static let lineWrap = "lineWrap"
        static let lineBlame = "lineBlame"
        static let autoFetch = "autoFetch"
        static let askBeforeGit = "askBeforeGit"
        static let backgroundProjects = "backgroundProjects"
        static let all = [language, appearance, editorFontSize, indentGuides, lineWrap, lineBlame, autoFetch,
                          askBeforeGit, backgroundProjects, previewScripts, previewAllowsNetwork, mermaidScript]
    }

    var language: AppLanguage {
        didSet {
            save(Key.language, language.rawValue)
            // What is taken from the file need not be a choice (`reload`)
            if !isReading { pinSystemLanguage(language) }
        }
    }
    var appearance: AppAppearance { didSet { save(Key.appearance, appearance.rawValue) } }
    /// The editor's font size in points, kept inside `fontSizeRange`
    var editorFontSize: Double {
        didSet {
            let clamped = Self.clamp(editorFontSize)
            if clamped != editorFontSize {
                editorFontSize = clamped
                return
            }
            save(Key.editorFontSize, editorFontSize)
        }
    }
    /// When the scripts of an HTML preview run. Off until allowed per preview, unless the user chose otherwise.
    var previewScripts: PreviewScripts {
        didSet {
            save(Key.previewScripts, previewScripts.rawValue)
            if previewScripts != oldValue { onPreviewPermissionsChanged?() }
        }
    }
    /// Whether HTML and Markdown previews may load from the network. Off unless the user chose otherwise.
    var previewAllowsNetwork: Bool {
        didSet {
            save(Key.previewAllowsNetwork, previewAllowsNetwork)
            if previewAllowsNetwork != oldValue { onPreviewPermissionsChanged?() }
        }
    }
    /// Called when one of the two settings before this changed, in the app or in the settings file: the previews
    /// that are kept and not on screen were made under the old ones (`Projects` sees to them)
    @ObservationIgnored var onPreviewPermissionsChanged: (() -> Void)?
    /// Where the user's copy of Mermaid is (`mermaid.min.js`), which draws the diagrams of Markdown previews.
    /// Empty when there is none: the app does not bring one.
    var mermaidScript: String {
        didSet {
            save(Key.mermaidScript, mermaidScript)
            if mermaidScript != oldValue { onMermaidChanged?() }
        }
    }
    /// Called when that changed, in the app or in the settings file (`Projects` passes it on)
    @ObservationIgnored var onMermaidChanged: (() -> Void)?
    /// The same as a file. nil for what is no full path; `~` stands for the home folder.
    var mermaidFile: URL? {
        let path = (mermaidScript as NSString).expandingTildeInPath
        // Said to be a file, so that the disk is not asked whether it is a folder
        return path.hasPrefix("/") ? URL(filePath: path, directoryHint: .notDirectory) : nil
    }
    /// What `checkMermaid` found last: there is a choice, and no file that can be read
    private(set) var mermaidUnreadable = false
    /// The files that the disk was asked about by that, and has not answered
    @ObservationIgnored private var askedAbout: Set<URL> = []

    /// Looks whether the chosen file can be read. The disk it is on may not answer, and keeps the thread that it was
    /// asked on: so not on the main thread, nor on one of the few that Swift's tasks share, and not again for the
    /// same file before there is an answer.
    func checkMermaid(_ canRead: @escaping @Sendable (URL) -> Bool = { FilePath.canRead($0) }) {
        guard let file = mermaidFile else {
            mermaidUnreadable = !mermaidScript.isEmpty
            return
        }
        guard askedAbout.insert(file).inserted else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let isReadable = canRead(file)
            Task { @MainActor in
                self.askedAbout.remove(file)
                if self.mermaidFile == file { self.mermaidUnreadable = !isReadable }
            }
        }
    }
    /// Whether the editor draws the thin lines down the levels of indentation. On unless the user chose
    /// otherwise.
    var indentGuides: Bool { didSet { save(Key.indentGuides, indentGuides) } }
    /// Which files wrap their long lines. Prose does unless the user chose otherwise; code goes on to the
    /// right, where its indentation keeps its shape.
    var lineWrap: LineWrap { didSet { save(Key.lineWrap, lineWrap.rawValue) } }
    /// Whether the editor says, at the end of the line the cursor is on, who last changed the line, when and
    /// with what commit. On unless the user chose otherwise; off, git is not asked.
    var lineBlame: Bool { didSet { save(Key.lineBlame, lineBlame) } }
    /// Whether the app fetches from the remote of the open repository every few minutes. Off unless the user
    /// chose otherwise: it is the app going out to the network by itself.
    var autoFetch: Bool { didSet { save(Key.autoFetch, autoFetch) } }
    /// In which repositories the user is asked before git is run. Those that have settings of their own that could run
    /// commands, unless the user chose otherwise.
    var askBeforeGit: GitPermissions.Policy {
        didSet {
            save(Key.askBeforeGit, askBeforeGit.rawValue)
            if askBeforeGit != oldValue { onAskBeforeGitChanged?() }
        }
    }
    /// Called when that changed, in the app or in the settings file (`Windows` sees to it)
    @ObservationIgnored var onAskBeforeGitChanged: (() -> Void)?
    /// Whether the projects that are not in front go on following the disk and git. Off unless the user chose
    /// otherwise: they catch up when they are shown again.
    var backgroundProjects: Bool {
        didSet {
            save(Key.backgroundProjects, backgroundProjects)
            if backgroundProjects != oldValue { onBackgroundProjectsChanged?() }
        }
    }
    /// Called when the setting above changed, in the app or in the settings file (`Projects` tells them)
    @ObservationIgnored var onBackgroundProjectsChanged: (() -> Void)?

    /// The settings file is there and cannot be read. Nothing is saved until it can be: the file is not
    /// written over.
    private(set) var fileUnreadable = false
    /// Where the settings file is, to tell the user
    var filePath: String? { file?.url.path }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let file: SettingsFile?
    @ObservationIgnored private let fallbackLanguage: AppLanguage
    /// Values are being taken from the file: they are not written back to it
    @ObservationIgnored private var isReading = false

    /// `fallbackLanguage` is the language until the user chooses one (the app passes the system's)
    init(defaults: UserDefaults, file: SettingsFile? = nil, fallbackLanguage: AppLanguage = .en) {
        self.defaults = defaults
        self.file = file
        self.fallbackLanguage = fallbackLanguage
        var values: [String: Any] = [:]
        if let file {
            switch file.read() {
            case .values(let stored): values = stored
            case .unreadable: fileUnreadable = true
            case .missing: break
            }
        } else {
            for key in Key.all { values[key] = defaults.object(forKey: key) }
        }
        let chosen = (values[Key.language] as? String).flatMap(AppLanguage.init(rawValue:))
        language = chosen ?? fallbackLanguage
        appearance = (values[Key.appearance] as? String).flatMap(AppAppearance.init(rawValue:)) ?? .system
        previewScripts = (values[Key.previewScripts] as? String).flatMap(PreviewScripts.init(rawValue:)) ?? .ask
        previewAllowsNetwork = Self.flag(values[Key.previewAllowsNetwork], default: false)
        mermaidScript = values[Key.mermaidScript] as? String ?? ""
        indentGuides = Self.flag(values[Key.indentGuides], default: true)
        lineWrap = (values[Key.lineWrap] as? String).flatMap(LineWrap.init(rawValue:)) ?? .text
        lineBlame = Self.flag(values[Key.lineBlame], default: true)
        autoFetch = Self.flag(values[Key.autoFetch], default: false)
        askBeforeGit = (values[Key.askBeforeGit] as? String).flatMap(GitPermissions.Policy.init(rawValue:)) ?? .unusual
        backgroundProjects = Self.flag(values[Key.backgroundProjects], default: false)
        editorFontSize = Self.clamp(values[Key.editorFontSize] as? Double ?? Self.defaultFontSize)
        // A language chosen before the app pinned it is pinned now, and one that is chosen no more is let go
        if !fileUnreadable { pinSystemLanguage(chosen) }
    }

    /// Takes in what the settings file says now (it was changed from outside the app, or by the app itself).
    /// A key that is not there, or whose value is not one the app knows, is the default. Nothing is written.
    func reload() {
        guard let file else { return }
        switch file.read() {
        case .missing:
            fileUnreadable = false
        case .unreadable:
            // Perhaps half written: what is set stays, and the next change of the file is read again
            fileUnreadable = true
        case .values(let values):
            fileUnreadable = false
            isReading = true
            defer { isReading = false }
            // Only what differs is set: setting a value tells every view that shows it
            let chosen = (values[Key.language] as? String).flatMap(AppLanguage.init(rawValue:))
            if (chosen ?? fallbackLanguage) != self.language { self.language = chosen ?? fallbackLanguage }
            pinSystemLanguage(chosen)
            let appearance = (values[Key.appearance] as? String).flatMap(AppAppearance.init(rawValue:)) ?? .system
            if appearance != self.appearance { self.appearance = appearance }
            let scripts = (values[Key.previewScripts] as? String).flatMap(PreviewScripts.init(rawValue:)) ?? .ask
            if scripts != previewScripts { previewScripts = scripts }
            let network = Self.flag(values[Key.previewAllowsNetwork], default: false)
            if network != previewAllowsNetwork { previewAllowsNetwork = network }
            let mermaid = values[Key.mermaidScript] as? String ?? ""
            if mermaid != mermaidScript { mermaidScript = mermaid }
            let guides = Self.flag(values[Key.indentGuides], default: true)
            if guides != indentGuides { indentGuides = guides }
            let wrap = (values[Key.lineWrap] as? String).flatMap(LineWrap.init(rawValue:)) ?? .text
            if wrap != lineWrap { lineWrap = wrap }
            let blame = Self.flag(values[Key.lineBlame], default: true)
            if blame != lineBlame { lineBlame = blame }
            let fetch = Self.flag(values[Key.autoFetch], default: false)
            if fetch != autoFetch { autoFetch = fetch }
            let asking = (values[Key.askBeforeGit] as? String).flatMap(GitPermissions.Policy.init(rawValue:)) ?? .unusual
            if asking != askBeforeGit { askBeforeGit = asking }
            let background = Self.flag(values[Key.backgroundProjects], default: false)
            if background != backgroundProjects { backgroundProjects = background }
            let size = Self.clamp(values[Key.editorFontSize] as? Double ?? Self.defaultFontSize)
            if size != editorFontSize { editorFontSize = size }
        }
    }

    /// What a stored yes or no says: a plain `true` or `false`, and the default for anything else. Opening
    /// previews to the network takes a plain `true`: nothing that only looks like it (a number, a word) does.
    private static func flag(_ value: Any?, default fallback: Bool) -> Bool {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return fallback }
        return number.boolValue
    }

    private static func clamp(_ size: Double) -> Double {
        min(max(size, fontSizeRange.lowerBound), fontSizeRange.upperBound)
    }

    private func save(_ key: String, _ value: Any) {
        guard !isReading else { return }
        if let file {
            if file.write([key: value]) {
                fileUnreadable = false
            } else if case .unreadable = file.read() {
                fileUnreadable = true
            }
        } else {
            defaults.set(value, forKey: key)
        }
    }

    /// Makes the strings that come from the system (the Window and Help menus, the standard menu items,
    /// dialogs) use the app's language: `AppleLanguages` in the app's own settings overrides the system's
    /// list. The system reads it when the app starts, so those strings change on the next launch. With no language
    /// chosen any more (nil) they follow the system again. Only what the app wrote itself is taken away: the user can
    /// choose a language for the app in the system's settings, which is kept in the same place.
    private func pinSystemLanguage(_ language: AppLanguage?) {
        if let language {
            defaults.set([language.rawValue], forKey: Self.systemLanguagesKey)
            defaults.set(language.rawValue, forKey: Self.pinnedLanguageKey)
        } else if let pinned = defaults.string(forKey: Self.pinnedLanguageKey) {
            if defaults.stringArray(forKey: Self.systemLanguagesKey) == [pinned] {
                defaults.removeObject(forKey: Self.systemLanguagesKey)
            }
            defaults.removeObject(forKey: Self.pinnedLanguageKey)
        }
    }

    private static let systemLanguagesKey = "AppleLanguages"
    /// The language the app has pinned, to tell that from one that was chosen in the system's settings
    private static let pinnedLanguageKey = "pinnedLanguage"

    /// The languages the user prefers, without the one that the app has pinned for itself
    static func preferredLanguages(defaults: UserDefaults) -> [String] {
        guard let pinned = defaults.string(forKey: pinnedLanguageKey), defaults.stringArray(forKey: systemLanguagesKey) == [pinned],
              let system = defaults.persistentDomain(forName: UserDefaults.globalDomain)?[systemLanguagesKey] as? [String]
        else { return Locale.preferredLanguages }
        return system
    }
}

/// The settings that were kept in the user defaults before there was a settings file, moved into the file.
/// Afterwards they are in the file alone: the old keys are taken out of the user defaults, but only after
/// the file was written.
///
/// Key by key, at every launch that still finds old keys: what the file already says stays (somebody may
/// have made the file before the app first ran with one), and what it does not say comes from the old
/// settings. The first time there is no file, the defaults are written too, so that the keys can be seen in
/// the file.
@MainActor
enum SettingsMigration {
    static func run(from defaults: UserDefaults, to file: SettingsFile) {
        let existing: [String: Any]
        let isNew: Bool
        switch file.read() {
        case .missing: (existing, isNew) = ([:], true)
        case .values(let values): (existing, isNew) = (values, false)
        // Nothing can be written: the old settings stay where they are for another launch
        case .unreadable: return
        }
        let oldKeys = (AppSettings.Key.all + [KeyBindingStore.settingsKey]).filter { defaults.object(forKey: $0) != nil }
        guard isNew || !oldKeys.isEmpty else { return }
        // Read the way they were read before there was a file, so that nothing is lost or changes its meaning
        let settings = AppSettings(defaults: defaults)
        let old: [String: Any] = [
            AppSettings.Key.language: settings.language.rawValue,
            AppSettings.Key.appearance: settings.appearance.rawValue,
            AppSettings.Key.editorFontSize: settings.editorFontSize,
            AppSettings.Key.previewScripts: settings.previewScripts.rawValue,
            AppSettings.Key.previewAllowsNetwork: settings.previewAllowsNetwork,
            AppSettings.Key.mermaidScript: settings.mermaidScript,
            AppSettings.Key.indentGuides: settings.indentGuides,
            AppSettings.Key.lineWrap: settings.lineWrap.rawValue,
            AppSettings.Key.lineBlame: settings.lineBlame,
            AppSettings.Key.autoFetch: settings.autoFetch,
            AppSettings.Key.askBeforeGit: settings.askBeforeGit.rawValue,
            AppSettings.Key.backgroundProjects: settings.backgroundProjects,
            KeyBindingStore.settingsKey: KeyBindingStore.fileValue(of: KeyBindingStore(defaults: defaults).overrides),
        ]
        var values: [String: Any?] = [:]
        for (key, value) in old where existing[key] == nil {
            // A language the user never chose is not written: the app goes on following the system's
            if oldKeys.contains(key) || (isNew && key != AppSettings.Key.language) { values[key] = value }
        }
        guard values.isEmpty || file.write(values) else { return }
        for key in oldKeys { defaults.removeObject(forKey: key) }
    }
}
