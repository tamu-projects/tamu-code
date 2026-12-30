import AppKit
import TamuCore

/// Everything the running app consists of, created once at launch and handed to whoever needs it. Nothing here
/// is a global: the models take what they need through their initializers. (What each window has of its own is in
/// `WindowContext`.)
@MainActor
final class AppContext {
    let settings: AppSettings
    let keyBindings: KeyBindingStore
    let windows: Windows
    let stage: WindowStage
    let prompts: AlertPrompts
    let dispatcher: ShortcutDispatcher
    let recorder: ShortcutRecorder
    let icons: IconLibrary
    /// The window of the app's scene
    var first: WindowContext { stage.context(of: windows.first) }

    /// Tells when the settings file was changed, by whoever
    private var settingsWatcher: FileWatcher?

    /// The settings file, the icon store and the icon cache are named by whoever builds the context, with no
    /// default: the app passes the user's, and anything else (a test, a drawing of the window) must not reach
    /// them by leaving an argument out.
    init(arguments: [String], defaults: UserDefaults, settingsFile: SettingsFile?, iconStore: IconStore?, iconCache: IconCache?) {
        icons = IconLibrary(store: iconStore, cache: iconCache)
        icons.load()
        if let settingsFile { SettingsMigration.run(from: defaults, to: settingsFile) }
        // Until a language is chosen in the settings, the app speaks the system's
        settings = AppSettings(defaults: defaults, file: settingsFile,
                               fallbackLanguage: .preferred(from: AppSettings.preferredLanguages(defaults: defaults)))
        keyBindings = KeyBindingStore(defaults: defaults, file: settingsFile)
        windows = Windows(settings: settings, keyBindings: keyBindings, sessionStore: SessionStore(defaults: defaults))
        stage = WindowStage(first: windows.first, icons: icons)
        prompts = AlertPrompts(settings: settings)
        dispatcher = ShortcutDispatcher(windows: windows)
        recorder = ShortcutRecorder(store: keyBindings)
        dispatcher.isRecording = { [recorder] in recorder.recording != nil }
        windows.prompts = prompts
        windows.restore(arguments: arguments)
        windows.presenter = stage
        if let settingsFile {
            // The folder is watched, not the file: a file that is saved by replacing it is another file
            // afterwards. The app's own writes come back here too and change nothing.
            settingsWatcher = FileWatcher(paths: [settingsFile.url.deletingLastPathComponent().path]) { [settings, keyBindings] _ in
                settings.reload()
                keyBindings.reload()
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Created on first use, which is when the first window is built: by then the application object exists.
    /// (Created together with the delegate, the editor's text view came before it, and AppKit complained
    /// that the font manager already existed.)
    private(set) lazy var context: AppContext = {
        // Known before a folder is opened again: the user is not asked twice
        GitPermissions.shared.keep(in: AppDefaults.store)
        return AppContext(arguments: Array(CommandLine.arguments.dropFirst()),
                          defaults: AppDefaults.store, settingsFile: .standard, iconStore: .standard, iconCache: .standard)
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        context.dispatcher.install()
        context.windows.presentOthers()
        // Set by the end of the launch: a launch that Finder's menu asked for has its folder delivered next.
        // Opened after the service has answered, because a question about unsaved edits would hold up Finder.
        NSApp.servicesProvider = FolderService { [context] urls, apart in
            DispatchQueue.main.async {
                NSApp.activate()
                // The window may be in the Dock, or have the settings in front of it
                context.stage.present(context.windows.current, at: nil)
                if apart { context.windows.openApart(urls) } else { context.windows.openExternal(urls) }
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        context.windows.prepareToQuit() ? .terminateNow : .terminateCancel
    }

    /// Finder's "Open With", a drop on the Dock icon, `open -a`
    func application(_ application: NSApplication, open urls: [URL]) {
        context.windows.openExternal(urls)
    }

    /// Picks up what the file watchers could not report, and git if it was installed meanwhile
    func applicationDidBecomeActive(_ notification: Notification) {
        context.windows.appBecameActive()
    }
}
