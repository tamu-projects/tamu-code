import AppKit
import Observation
import TamuCore

/// Records a new shortcut for a command in the settings. While it records, the next key press becomes the
/// command's shortcut: Esc cancels, Delete takes the shortcut away, a key that cannot be a shortcut (a plain
/// letter) is swallowed and the recording goes on.
@MainActor
@Observable
final class ShortcutRecorder {
    /// The command a shortcut is being recorded for
    private(set) var recording: CommandID?
    @ObservationIgnored private let store: KeyBindingStore
    @ObservationIgnored private var monitor: Any?

    init(store: KeyBindingStore) { self.store = store }

    func start(_ id: CommandID) {
        stop()
        recording = id
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // The monitor is called on the main thread. Take what is needed out of the event before entering
            // the main actor: NSEvent is not Sendable.
            let keyCode = event.keyCode
            let plain = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                .subtracting([.capsLock, .numericPad, .function]).isEmpty
            let binding = KeyBinding.from(event: event)
            let taken = MainActor.assumeIsolated {
                self?.record(keyCode: keyCode, plain: plain, binding: binding) ?? false
            }
            return taken ? nil : event
        }
    }

    /// One key press while recording. False when nothing is being recorded (the key is not taken).
    func record(keyCode: UInt16, plain: Bool, binding: KeyBinding?) -> Bool {
        guard let id = recording else { return false }
        if plain, keyCode == 53 { // Esc
            stop()
        } else if plain, keyCode == 51 { // Delete
            store.set(nil, for: id)
            stop()
        } else if let binding {
            store.set(binding, for: id)
            stop()
        }
        return true
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
    }
}
