import AppKit
import SwiftUI

/// A one-line text field that takes the keyboard when told to, and reports the keys a list next to it needs.
/// (SwiftUI's own focus state did not take the keyboard reliably in the previous app: it depended on timing.)
///
/// While `wantsFocus` is true the field takes the keyboard as soon as it can, and calls `onFocus` once it has it.
/// `onCommand` gets ↑, ↓, Return and Esc; returning true keeps the field from handling the key itself.
struct FocusableTextField: NSViewRepresentable {
    enum Command { case up, down, submit, cancel }

    @Binding var text: String
    var placeholder: String
    var fontSize: CGFloat = 13
    var wantsFocus = false
    /// What is selected when the field takes the keyboard; nil puts the cursor behind the text
    var selectionOnFocus: NSRange?
    /// The mouse went down outside the field while it had the keyboard. Called after the click has reached
    /// what it was for; the argument says whether the field still has the keyboard then (a click on most of
    /// the window's views does not take it away). Not called for the window's close button. nil does not watch the
    /// clicks.
    var onOutsideClick: ((Bool) -> Void)?
    /// The field gave up the keyboard (another view took it, or the field went away)
    var onBlur: () -> Void = {}
    var onFocus: () -> Void = {}
    var onCommand: (Command) -> Bool = { _ in false }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: FocusableTextField

        init(_ parent: FocusableTextField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func controlTextDidEndEditing(_ notification: Notification) { parent.onBlur() }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveUp(_:)): parent.onCommand(.up)
            case #selector(NSResponder.moveDown(_:)): parent.onCommand(.down)
            case #selector(NSResponder.insertNewline(_:)): parent.onCommand(.submit)
            case #selector(NSResponder.cancelOperation(_:)): parent.onCommand(.cancel)
            default: false
            }
        }
    }

    final class Field: NSTextField {
        /// Called once the field has the keyboard; nil when nothing is asked for
        private var whenFocused: (() -> Void)?
        var selectionOnFocus: NSRange?
        var onOutsideClick: ((Bool) -> Void)?
        private var clickMonitor: Any?

        /// A request made before the field is in a window is served when it gets there
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { stopWatchingClicks() }
            takeFocus()
        }

        /// A click on a SwiftUI view does not move the keyboard, so the field would never hear that the user
        /// went elsewhere. The clicks of the field's window are watched instead; they are passed on untouched.
        private func watchClicks() {
            guard clickMonitor == nil, onOutsideClick != nil else { return }
            let buttons: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            clickMonitor = NSEvent.addLocalMonitorForEvents(matching: buttons) { [weak self] event in
                // The monitor is called on the main thread. NSEvent is not Sendable: take out what is needed.
                let window = event.window
                let location = event.locationInWindow
                MainActor.assumeIsolated {
                    guard let self, window === self.window, self.currentEditor() != nil,
                          !self.bounds.contains(self.convert(location, from: nil)) else { return }
                    // Closing the window quits, which asks about unsaved edits before anything is done. What the
                    // text is for could ask and save on its own, and would come first.
                    if let button = window?.standardWindowButton(.closeButton),
                       button.bounds.contains(button.convert(location, from: nil)) { return }
                    // After the click was delivered: what it leads to may put up an alert, and only then is it
                    // known whether the click took the keyboard
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        self.onOutsideClick?(self.currentEditor() != nil)
                    }
                }
                return event
            }
        }

        func stopWatchingClicks() {
            if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
            clickMonitor = nil
        }

        func requestFocus(_ done: @escaping () -> Void) {
            whenFocused = done
            // Not inside SwiftUI's update of the view: `done` changes what the views show
            if window != nil { DispatchQueue.main.async { [weak self] in self?.takeFocus() } }
        }

        private func takeFocus() {
            guard let done = whenFocused, let window else { return }
            if currentEditor() == nil {
                guard window.makeFirstResponder(self) else { return }
                // The cursor goes behind the text that is already there, unless a selection was asked for
                let length = stringValue.utf16.count
                let wanted = selectionOnFocus.flatMap { NSMaxRange($0) <= length ? $0 : nil }
                currentEditor()?.selectedRange = wanted ?? NSRange(location: length, length: 0)
                // Inside a table (the file tree) the system gives the editor a background, a little larger than
                // the field. The field draws none, and neither does its editor.
                currentEditor()?.drawsBackground = false
                watchClicks()
            }
            whenFocused = nil
            done()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.lineBreakMode = .byClipping
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        return field
    }

    static func dismantleNSView(_ field: Field, coordinator: Coordinator) {
        field.stopWatchingClicks()
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        field.placeholderString = placeholder
        field.font = .systemFont(ofSize: fontSize)
        field.selectionOnFocus = selectionOnFocus
        field.onOutsideClick = onOutsideClick
        if wantsFocus { field.requestFocus(onFocus) }
    }
}
