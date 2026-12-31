import SwiftUI

/// Where the program starts: as the app, or as the process that draws one SVG for it
@main
enum Launch {
    @MainActor static func main() {
        if CommandLine.arguments.dropFirst().first == SVGDrawer.argument { SVGDrawer.run() }
        TamuCodeApp.main()
    }
}

struct TamuCodeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        // Paths on the command line are opened by the app itself (`Windows.restore`). Left to AppKit,
        // they turn the launch into an "open documents" launch, for which no window is created.
        // The tooltips are the system's, and the system reads how long it waits before showing one from this
        // default when it makes its tooltip manager. Registered, not written: nothing is stored, and a value
        // the user set with `defaults write` still comes first.
        UserDefaults.standard.register(defaults: ["NSTreatUnknownArgumentsAsOpen": "NO",
                                                  "NSInitialToolTipDelay": Theme.Motion.tooltipDelay])
        // Come to the front and take key input even when launched outside an .app bundle (`swift run`)
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate()
    }

    var body: some Scene {
        Window("Tamu Code", id: "main") {
            MainWindow(context: delegate.context.first)
        }
        .defaultSize(Theme.Metrics.windowDefault)
        // The content reaches up under the title bar and draws it (`TitleBar`); the window adds its buttons
        .windowStyle(.hiddenTitleBar)
        .commands { AppCommands(windows: delegate.context.windows) }

        // The settings window. It is not a main scene: the app still has the one main window above, and
        // `WindowStage` makes those beside it.
        Settings {
            SettingsView(context: delegate.context)
        }
    }
}
