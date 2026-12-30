import AppKit
import TamuCore

/// Receives every key press before anything else in the app, looks it up in the key bindings and runs the command.
///
/// Menu key equivalents alone are not enough: AppKit hands keys without ⌘ (⌥↑, ⌃G) to the text view before the
/// menu sees them, and SwiftUI updates a menu, and with it a changed shortcut, only when the menu is opened.
@MainActor
final class ShortcutDispatcher {
    private let windows: Windows
    private var monitor: Any?
    /// True while the settings record a new shortcut: the keys belong to the recorder then
    var isRecording: () -> Bool = { false }

    init(windows: Windows) { self.windows = windows }

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // The monitor is called on the main thread. Take what is needed out of the event before entering
            // the main actor: NSEvent is not Sendable.
            let binding = KeyBinding.from(event: event)
            let window = event.window
            let handled = MainActor.assumeIsolated {
                guard let self, let binding, let window, Self.isEditorWindow(window) else { return false }
                let composing = (window.firstResponder as? NSTextInputClient)?.hasMarkedText() == true
                return self.dispatch(binding, isComposing: composing)
            }
            return handled ? nil : event
        }
    }

    /// Runs the command bound to the key, in the project in front in the current window, or goes to the tab the
    /// number key is for. False when the key is not taken: nothing is bound to it, the command cannot run now, a
    /// shortcut is being recorded, or an IME composition is under way (the key belongs to the input method then).
    func dispatch(_ binding: KeyBinding, isComposing: Bool) -> Bool {
        let workspace = windows.current.workspace
        guard !isRecording(), !isComposing else { return false }
        guard let command = workspace.keyBindings.command(for: binding) else {
            return TabKey(binding).map(show) ?? false
        }
        guard workspace.canPerform(command) else { return false }
        workspace.perform(command)
        return true
    }

    /// False when there is no tab at that place
    private func show(_ key: TabKey) -> Bool {
        let projects = windows.current
        switch key {
        case .file(let place):
            let tabs = projects.workspace.tabs
            guard tabs.indices.contains(place) else { return false }
            projects.workspace.activate(tabs[place])
        case .project(let place):
            let tabs = projects.tabs
            guard tabs.indices.contains(place) else { return false }
            projects.show(tabs[place])
        }
        return true
    }

    /// Keys are not taken away from the settings window, dialogs and panels
    static func isEditorWindow(_ window: NSWindow) -> Bool {
        if window is NSPanel || window.sheetParent != nil || window.attachedSheet != nil { return false }
        let identifier = window.identifier?.rawValue ?? ""
        return !identifier.localizedCaseInsensitiveContains("settings")
    }
}
