import SwiftUI
import AppKit

/// One keyboard shortcut. Stored as JSON in the user's settings.
struct KeyBinding: Codable, Hashable, Sendable {
    /// A single-character key (letters in lowercase) or a special key name ("up", "return", "f5", …)
    var key: String
    var command = false
    var shift = false
    var option = false
    var control = false

    init(_ key: String, _ modifiers: EventModifiers = .command) {
        self.key = key
        command = modifiers.contains(.command)
        shift = modifiers.contains(.shift)
        option = modifiers.contains(.option)
        control = modifiers.contains(.control)
    }

    var modifiers: EventModifiers {
        var m: EventModifiers = []
        if command { m.insert(.command) }
        if shift { m.insert(.shift) }
        if option { m.insert(.option) }
        if control { m.insert(.control) }
        return m
    }

    private static let specialKeys: [String: (KeyEquivalent, String)] = [
        "up": (.upArrow, "↑"), "down": (.downArrow, "↓"), "left": (.leftArrow, "←"), "right": (.rightArrow, "→"),
        "return": (.return, "↩"), "tab": (.tab, "⇥"), "delete": (.delete, "⌫"), "forwardDelete": (.deleteForward, "⌦"),
        "escape": (.escape, "⎋"), "space": (.space, "Space"), "home": (.home, "↖"), "end": (.end, "↘"),
        "pageUp": (.pageUp, "⇞"), "pageDown": (.pageDown, "⇟"),
    ]
    /// keyCode → special key name
    private static let keyCodes: [UInt16: String] = [
        126: "up", 125: "down", 123: "left", 124: "right", 36: "return", 76: "return", 48: "tab",
        51: "delete", 117: "forwardDelete", 53: "escape", 49: "space", 115: "home", 119: "end",
        116: "pageUp", 121: "pageDown",
        122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6", 98: "f7", 100: "f8",
        101: "f9", 109: "f10", 103: "f11", 111: "f12",
    ]

    private var functionKeyNumber: Int? {
        guard key.count >= 2, key.first == "f", let n = Int(key.dropFirst()), (1...12).contains(n) else { return nil }
        return n
    }

    var keyEquivalent: KeyEquivalent? {
        if let s = Self.specialKeys[key] { return s.0 }
        if let n = functionKeyNumber, let scalar = UnicodeScalar(NSF1FunctionKey + n - 1) {
            return KeyEquivalent(Character(scalar))
        }
        guard key.count == 1, let c = key.first else { return nil }
        return KeyEquivalent(c)
    }

    var shortcut: KeyboardShortcut? {
        keyEquivalent.map { KeyboardShortcut($0, modifiers: modifiers) }
    }

    var display: String {
        var s = ""
        if control { s += "⌃" }
        if option { s += "⌥" }
        if shift { s += "⇧" }
        if command { s += "⌘" }
        if let special = Self.specialKeys[key] { s += special.1 }
        else if let n = functionKeyNumber { s += "F\(n)" }
        else { s += key.uppercased() }
        return s
    }

    // MARK: - As text, in the settings file

    /// The shortcut as it is written in the settings file: the modifiers and the key joined by "+", as in
    /// "cmd+shift+p", "ctrl+g", "cmd+up", "f5"
    var text: String {
        var parts: [String] = []
        if control { parts.append("ctrl") }
        if option { parts.append("opt") }
        if shift { parts.append("shift") }
        if command { parts.append("cmd") }
        return (parts + [key]).joined(separator: "+")
    }

    /// Reads what `text` writes, and the longer names of the modifiers. nil for anything that is not a
    /// shortcut the app can run: an unknown key, or a plain character without a modifier (it would be typed).
    init?(text: String) {
        // The key can be "+" itself: "cmd++"
        var parts = text.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        var key = parts.popLast() ?? ""
        if key.isEmpty, parts.last == "" {
            parts.removeLast()
            key = "+"
        }
        var modifiers: EventModifiers = []
        for part in parts {
            switch part.lowercased() {
            case "cmd", "command": modifiers.insert(.command)
            case "shift": modifiers.insert(.shift)
            case "opt", "option", "alt": modifiers.insert(.option)
            case "ctrl", "control": modifiers.insert(.control)
            default: return nil
            }
        }
        let name = Self.specialKeys.keys.first { $0.lowercased() == key.lowercased() }
        self.init(name ?? key.lowercased(), modifiers)
        let isFunction = functionKeyNumber != nil
        guard name != nil || isFunction || self.key.count == 1 else { return nil }
        guard isFunction || !modifiers.subtracting(.shift).isEmpty else { return nil }
    }

    /// Builds a binding from a key event. A plain character without modifiers cannot be bound, so the result is nil.
    static func from(event: NSEvent) -> KeyBinding? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var mods: EventModifiers = []
        if flags.contains(.command) { mods.insert(.command) }
        if flags.contains(.shift) { mods.insert(.shift) }
        if flags.contains(.option) { mods.insert(.option) }
        if flags.contains(.control) { mods.insert(.control) }

        if let name = keyCodes[event.keyCode] {
            let isFunction = name.hasPrefix("f") && name.count <= 3
            guard isFunction || !mods.subtracting(.shift).isEmpty else { return nil }
            return KeyBinding(name, mods)
        }
        guard !mods.subtracting(.shift).isEmpty,
              let chars = event.charactersIgnoringModifiers, let c = chars.first else { return nil }
        var key = String(c)
        if c.isLetter {
            key = key.lowercased()
        } else if mods.contains(.shift), let base = event.characters(byApplyingModifiers: []), base != chars {
            // A symbol typed with Shift, such as "+", is represented by the symbol itself, without Shift
            mods.remove(.shift)
        }
        return KeyBinding(key, mods)
    }
}
