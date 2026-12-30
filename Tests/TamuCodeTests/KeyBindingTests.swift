import AppKit
import Foundation
import Testing
import TamuCore
@testable import TamuCode

@Suite struct KeyBindingTests {
    @Test func displayAndCodable() throws {
        let b = KeyBinding("k", [.command, .shift])
        #expect(b.display == "⇧⌘K")
        #expect(KeyBinding("up", .option).display == "⌥↑")
        #expect(KeyBinding("f5", []).display == "F5")
        let data = try JSONEncoder().encode(["x": Optional(b), "y": nil] as [String: KeyBinding?])
        let back = try JSONDecoder().decode([String: KeyBinding?].self, from: data)
        #expect(back["x"] == .some(b))
        #expect(back["y"] == .some(nil))
    }

    @Test func defaultBindingsHaveNoConflicts() {
        let bindings = CommandID.allCases.compactMap(\.defaultBinding)
        #expect(Set(bindings).count == bindings.count)
        // Nor with the keys that lead to the tabs
        #expect(bindings.compactMap(TabKey.init).isEmpty)
    }

    /// A version that brings a new shortcut does not take the key away from the command the user gave it to
    @MainActor @Test func aKeyTheUserGaveToACommandStaysWithIt() throws {
        let scratch = try ScratchDefaults(), store = KeyBindingStore(defaults: scratch.defaults)
        let key = try #require(CommandID.showCommitGraph.defaultBinding)
        for id in [CommandID.openFolder, .foldAll] {
            store.set(key, for: id)
            #expect(store.command(for: key) == id)
            store.reset(id)
        }
        #expect(store.command(for: key) == .showCommitGraph)
    }

    @Test func theNumberKeysLeadToTheFirstTenTabs() {
        #expect(TabKey(KeyBinding("1")) == .file(0))
        #expect(TabKey(KeyBinding("9")) == .file(8))
        #expect(TabKey(KeyBinding("0")) == .file(9))
        #expect(TabKey(KeyBinding("1", [.command, .option])) == .project(0))
        for binding in [KeyBinding("1", .control), KeyBinding("1", [.command, .shift]), KeyBinding("a"), KeyBinding("f1")] {
            #expect(TabKey(binding) == nil)
        }
        for place in 0..<10 {
            #expect(TabKey.file(place).binding.flatMap(TabKey.init) == .file(place))
            #expect(TabKey.project(place).binding.flatMap(TabKey.init) == .project(place))
        }
        #expect(TabKey.project(9).binding?.display == "⌥⌘0")
        #expect(TabKey.file(10).binding == nil)
    }
}

@MainActor @Suite struct KeyBindingStoreTests {
    @Test func changesArePersistedAsDifferencesFromTheDefaults() throws {
        let scratch = try ScratchDefaults()
        let store = KeyBindingStore(defaults: scratch.defaults)
        var changes = 0
        store.onChange = { changes += 1 }
        #expect(store.binding(for: .save) == KeyBinding("s"))
        #expect(store.command(for: KeyBinding("s")) == .save)

        let custom = KeyBinding("s", [.command, .control])
        store.set(custom, for: .save)
        store.set(nil, for: .quickOpen)
        #expect(changes == 2)
        #expect(store.isCustomized(.save))
        #expect(store.command(for: custom) == .save)
        #expect(store.command(for: KeyBinding("s")) == nil)
        #expect(store.binding(for: .quickOpen) == nil)

        // A second store reads what the first one wrote
        let reloaded = KeyBindingStore(defaults: scratch.defaults)
        #expect(reloaded.binding(for: .save) == custom)
        #expect(reloaded.binding(for: .quickOpen) == nil)
        #expect(reloaded.isCustomized(.quickOpen))

        // Setting the default again removes the override
        store.set(KeyBinding("s"), for: .save)
        #expect(!store.isCustomized(.save))
        store.resetAll()
        #expect(store.binding(for: .quickOpen) == KeyBinding("p"))
        #expect(KeyBindingStore(defaults: scratch.defaults).overrides.isEmpty)
    }

    @Test func conflictsListTheOtherCommandsWithTheSameKey() throws {
        let scratch = try ScratchDefaults()
        let store = KeyBindingStore(defaults: scratch.defaults)
        #expect(store.conflicts(for: .save).isEmpty)
        store.set(KeyBinding("s"), for: .find)
        #expect(store.conflicts(for: .save) == [.find])
        #expect(store.conflicts(for: .find) == [.save])
        // The one the user gave the key to gets it, and of two of those the first in the list
        #expect(store.command(for: KeyBinding("s")) == .find)
        store.set(KeyBinding("s"), for: .replace)
        #expect(store.command(for: KeyBinding("s")) == .find)
        store.reset(.replace)
        store.reset(.find)
        #expect(store.conflicts(for: .save).isEmpty)
    }
}

@MainActor @Suite struct ShortcutRecorderTests {
    @Test func theNextKeyBecomesTheShortcut() throws {
        let scratch = try ScratchDefaults()
        let store = KeyBindingStore(defaults: scratch.defaults)
        let recorder = ShortcutRecorder(store: store)
        // Nothing is recorded: the key is left alone
        #expect(!recorder.record(keyCode: 40, plain: false, binding: KeyBinding("k")))

        recorder.start(.save)
        #expect(recorder.recording == .save)
        // A key that cannot be a shortcut is swallowed, and the recording goes on
        #expect(recorder.record(keyCode: 0, plain: true, binding: nil))
        #expect(recorder.recording == .save)
        #expect(recorder.record(keyCode: 40, plain: false, binding: KeyBinding("k", [.command, .control])))
        #expect(recorder.recording == nil)
        #expect(store.binding(for: .save) == KeyBinding("k", [.command, .control]))
    }

    @Test func escapeCancelsAndDeleteTakesTheShortcutAway() throws {
        let scratch = try ScratchDefaults()
        let store = KeyBindingStore(defaults: scratch.defaults)
        let recorder = ShortcutRecorder(store: store)

        recorder.start(.save)
        #expect(recorder.record(keyCode: 53, plain: true, binding: nil))
        #expect(recorder.recording == nil)
        #expect(store.binding(for: .save) == KeyBinding("s"))

        recorder.start(.save)
        #expect(recorder.record(keyCode: 51, plain: true, binding: nil))
        #expect(recorder.recording == nil)
        #expect(store.binding(for: .save) == nil)

        // With a modifier, Delete is a key like any other
        recorder.start(.find)
        #expect(recorder.record(keyCode: 51, plain: false, binding: KeyBinding("delete")))
        #expect(store.binding(for: .find) == KeyBinding("delete"))
    }
}

@MainActor @Suite struct KeyEventTests {
    private func event(_ chars: String, _ ignoring: String, code: UInt16, _ flags: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                         context: nil, characters: chars, charactersIgnoringModifiers: ignoring,
                         isARepeat: false, keyCode: code)!
    }

    @Test func recordsLettersArrowsAndRejectsPlainKeys() {
        #expect(KeyBinding.from(event: event("K", "K", code: 40, [.command, .shift])) == KeyBinding("k", [.command, .shift]))
        #expect(KeyBinding.from(event: event("", "", code: 126, [.option])) == KeyBinding("up", .option))
        #expect(KeyBinding.from(event: event("", "", code: 96, [])) == KeyBinding("f5", []))
        #expect(KeyBinding.from(event: event("a", "a", code: 0, [])) == nil)          // a character without modifiers cannot be bound
        #expect(KeyBinding.from(event: event("A", "A", code: 0, [.shift])) == nil)    // neither can one with Shift alone
    }
}
