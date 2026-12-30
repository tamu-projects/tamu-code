import Foundation
import Observation
import TamuCore

extension CommandID {
    /// The shortcut a command has until the user changes it
    var defaultBinding: KeyBinding? {
        switch self {
        case .openFolder: KeyBinding("o")
        case .closeProject: KeyBinding("w", [.command, .shift])
        case .quickOpen: KeyBinding("p")
        case .commandPalette: KeyBinding("p", [.command, .shift])
        case .save: KeyBinding("s")
        case .saveAll: KeyBinding("s", [.command, .option])
        case .closeTab: KeyBinding("w")
        case .closeAllTabs: KeyBinding("w", [.command, .option])
        case .reopenClosedTab: KeyBinding("t", [.command, .shift])
        case .find: KeyBinding("f")
        case .replace: KeyBinding("f", [.command, .option])
        case .findNext: KeyBinding("g")
        case .findPrevious: KeyBinding("g", [.command, .shift])
        case .useSelectionForFind: KeyBinding("e")
        case .selectLine: KeyBinding("l")
        case .moveLineUp: KeyBinding("up", .option)
        case .moveLineDown: KeyBinding("down", .option)
        case .duplicateLine: KeyBinding("down", [.option, .shift])
        case .deleteLine: KeyBinding("k", [.command, .shift])
        case .insertLineBelow: KeyBinding("return")
        case .insertLineAbove: KeyBinding("return", [.command, .shift])
        case .indentLines: KeyBinding("]")
        case .outdentLines: KeyBinding("[")
        case .toggleComment: KeyBinding("/")
        case .goToLine: KeyBinding("g", .control)
        case .jumpToBracket: KeyBinding("m", [.command, .shift])
        case .nextTab: KeyBinding("tab", .control)
        case .previousTab: KeyBinding("tab", [.control, .shift])
        case .nextProject: KeyBinding("right", [.command, .option])
        case .previousProject: KeyBinding("left", [.command, .option])
        case .toggleSidebar: KeyBinding("b")
        case .showExplorer: KeyBinding("e", [.command, .shift])
        case .showSearch: KeyBinding("f", [.command, .shift])
        case .showSourceControl: KeyBinding("g", [.control, .shift])
        case .showCommitGraph: KeyBinding("h", [.control, .shift])
        case .refreshGit: nil
        case .togglePreview: KeyBinding("v", [.command, .shift])
        case .toggleSplitPreview: KeyBinding("v", [.command, .option])
        case .togglePreviewScripts: nil
        case .toggleLineWrap: KeyBinding("z", .option)
        case .fold: KeyBinding("[", [.command, .option])
        case .unfold: KeyBinding("]", [.command, .option])
        case .foldAll, .unfoldAll: nil
        case .zoomIn: KeyBinding("+")
        case .zoomOut: KeyBinding("-")
        case .resetZoom: KeyBinding("0", [.command, .control]) // ⌘0 leads to a tab (`TabKey`)
        }
    }
}

/// The shortcuts the user changed (only the differences from the defaults).
///
/// The app keeps them in the settings file, under `keyBindings`: an object from the name of a command to its
/// shortcut as text ("cmd+shift+p"), or to null for a command that has none any more. `reload` takes in a
/// change made to the file from outside. Without a file (the tests) they are kept in the user defaults, as
/// they were before there was a file.
@MainActor
@Observable
final class KeyBindingStore {
    /// An entry with a nil value means "changed to no shortcut"
    private(set) var overrides: [String: KeyBinding?] = [:]
    /// Called after every change (the menus have to be told: SwiftUI updates a menu only when it opens)
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let file: SettingsFile?
    /// Key to command, for dispatching key events
    @ObservationIgnored private var lookup: [KeyBinding: CommandID]?
    /// The name of the shortcuts in the settings file and in the user defaults
    static let settingsKey = "keyBindings"

    init(defaults: UserDefaults, file: SettingsFile? = nil) {
        self.defaults = defaults
        self.file = file
        if let file {
            if case .values(let values) = file.read() { overrides = Self.overrides(fromFile: values[Self.settingsKey]) }
        } else if let data = defaults.data(forKey: Self.settingsKey),
                  let decoded = try? JSONDecoder().decode([String: KeyBinding?].self, from: data) {
            overrides = decoded
        }
    }

    /// Takes in what the settings file says now. A file that cannot be read changes nothing.
    func reload() {
        guard let file, case .values(let values) = file.read() else { return }
        let stored = Self.overrides(fromFile: values[Self.settingsKey])
        guard stored != overrides else { return }
        overrides = stored
        lookup = nil
        onChange?()
    }

    /// The shortcuts as the settings file has them
    static func fileValue(of overrides: [String: KeyBinding?]) -> [String: Any] {
        overrides.mapValues { $0.map { $0.text as Any } ?? NSNull() }
    }

    /// Reads what `fileValue` writes. What is not a command or not a shortcut is left out: that command
    /// keeps its default.
    static func overrides(fromFile value: Any?) -> [String: KeyBinding?] {
        var overrides: [String: KeyBinding?] = [:]
        for (name, shortcut) in value as? [String: Any] ?? [:] where CommandID(rawValue: name) != nil {
            if shortcut is NSNull {
                overrides.updateValue(nil, forKey: name)
            } else if let text = shortcut as? String, let binding = KeyBinding(text: text) {
                overrides.updateValue(binding, forKey: name)
            }
        }
        return overrides
    }

    func binding(for id: CommandID) -> KeyBinding? {
        if let changed = overrides[id.rawValue] { return changed }
        return id.defaultBinding
    }

    /// The command a key runs. When several commands share a key, one the user gave it to wins (a new version can bring
    /// a default that is taken already), and then the first in the list.
    func command(for binding: KeyBinding) -> CommandID? {
        if lookup == nil {
            var map: [KeyBinding: CommandID] = [:]
            for id in CommandID.allCases.filter(isCustomized) + CommandID.allCases {
                if let b = self.binding(for: id), map[b] == nil { map[b] = id }
            }
            lookup = map
        }
        return lookup?[binding]
    }

    /// The number key that leads to a tab, to be shown with it. nil when there is none for its place, and when the
    /// user gave the key to a command.
    func tabKey(_ tab: TabKey) -> KeyBinding? {
        tab.binding.flatMap { command(for: $0) == nil ? $0 : nil }
    }

    func isCustomized(_ id: CommandID) -> Bool { overrides[id.rawValue] != nil }

    func set(_ binding: KeyBinding?, for id: CommandID) {
        takeInFile()
        if binding == id.defaultBinding {
            overrides.removeValue(forKey: id.rawValue)
        } else {
            overrides.updateValue(binding, forKey: id.rawValue)
        }
        save()
    }

    func reset(_ id: CommandID) {
        takeInFile()
        overrides.removeValue(forKey: id.rawValue)
        save()
    }

    /// The shortcuts are written as a whole. Before one of them is changed, the others are taken from the
    /// file as it is now: a shortcut somebody changed there a moment ago, which `reload` has not brought in
    /// yet, would be written back as it was read earlier.
    private func takeInFile() {
        guard let file, case .values(let values) = file.read() else { return }
        overrides = Self.overrides(fromFile: values[Self.settingsKey])
    }

    func resetAll() {
        overrides = [:]
        save()
    }

    /// The other commands that have the same key
    func conflicts(for id: CommandID) -> [CommandID] {
        guard let b = binding(for: id) else { return [] }
        return CommandID.allCases.filter { $0 != id && binding(for: $0) == b }
    }

    private func save() {
        lookup = nil
        if let file {
            file.write([Self.settingsKey: Self.fileValue(of: overrides)])
        } else if let data = try? JSONEncoder().encode(overrides) {
            defaults.set(data, forKey: Self.settingsKey)
        }
        onChange?()
    }
}
