import Foundation
import os
import Testing
import TamuCore
@testable import TamuCode

@Suite struct SettingsFileTests {
    @Test func aWriteChangesTheKeysItIsGivenAndKeepsTheRest() throws {
        let dir = try TempDir()
        let file = SettingsFile(url: dir.path("app/settings.json"))
        guard case .missing = file.read() else { Issue.record("expected no file"); return }
        // The folder is made with the file
        #expect(file.write(["appearance": "dark", "editorFontSize": 14]))
        try dir.file("app/settings.json", #"{"appearance": "dark", "editorFontSize": 14, "somebodyElses": {"a": [1, 2]}}"#)

        #expect(file.write(["editorFontSize": 16, "appearance": nil, "language": "ja"]))
        guard case .values(let values) = file.read() else { Issue.record("expected values"); return }
        #expect(values["editorFontSize"] as? Int == 16)
        #expect(values["appearance"] == nil)
        #expect(values["language"] as? String == "ja")
        #expect((values["somebodyElses"] as? [String: [Int]]) == ["a": [1, 2]])
        // One key to a line, in an order that does not change: it is read and edited by hand
        #expect(try dir.read("app/settings.json") == """
        {
          "editorFontSize" : 16,
          "language" : "ja",
          "somebodyElses" : {
            "a" : [
              1,
              2
            ]
          }
        }

        """)
        #expect(try dir.entries("app") == ["settings.json"])
    }

    /// Half written by an editor, or not a settings file at all: what is there is the user's, and it stays
    @Test(arguments: ["{ \"appearance\": ", "[1, 2]", "\"text\"", ""])
    func aFileThatCannotBeReadIsNotWrittenOver(content: String) throws {
        let dir = try TempDir()
        let file = SettingsFile(url: try dir.file("settings.json", content))
        guard case .unreadable = file.read() else { Issue.record("expected unreadable"); return }
        #expect(!file.write(["appearance": "dark"]))
        #expect(try dir.read("settings.json") == content)
    }
}

@MainActor
@Suite struct AppSettingsFileTests {
    @MainActor private struct Harness {
        let dir = try! TempDir()
        let scratch = try! ScratchDefaults()
        var file: SettingsFile { SettingsFile(url: dir.path("settings.json")) }
        func settings(fallback: AppLanguage = .en) -> AppSettings {
            AppSettings(defaults: scratch.defaults, file: file, fallbackLanguage: fallback)
        }
        func stored() throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file.url)) as? [String: Any])
        }
    }

    @Test func withAFileTheSettingsAreKeptInItAndNowhereElse() throws {
        let h = Harness()
        let settings = h.settings(fallback: .ja)
        // Nothing is written by reading
        #expect(!FileManager.default.fileExists(atPath: h.file.url.path))
        #expect(settings.language == .ja)
        #expect(settings.appearance == .system)
        #expect(settings.editorFontSize == 13)
        #expect(settings.filePath == h.file.url.path)

        settings.appearance = .dark
        settings.editorFontSize = 99
        settings.previewScripts = .never
        settings.previewAllowsNetwork = true
        settings.language = .en
        let stored = try h.stored()
        #expect(stored["appearance"] as? String == "dark")
        #expect(stored["editorFontSize"] as? Double == 40)
        #expect(stored["previewScripts"] as? String == "never")
        #expect(stored["previewAllowsNetwork"] as? Bool == true)
        #expect(stored["language"] as? String == "en")
        // In the user defaults only the language the system's own strings follow
        let domain = h.scratch.defaults.persistentDomain(forName: h.scratch.name) ?? [:]
        #expect(Set(domain.keys) == ["AppleLanguages", "pinnedLanguage"])

        let again = h.settings(fallback: .ja)
        #expect(again.appearance == .dark)
        #expect(again.editorFontSize == 40)
        #expect(again.previewScripts == .never)
        #expect(again.previewAllowsNetwork)
        #expect(again.language == .en)
    }

    @Test func aMermaidThatCannotBeReadIsSaidToBe() async throws {
        let h = Harness()
        let settings = h.settings()
        settings.checkMermaid()
        #expect(!settings.mermaidUnreadable) // none is chosen
        settings.mermaidScript = "tools/mermaid.js" // no full path
        settings.checkMermaid()
        #expect(settings.mermaidUnreadable)
        settings.mermaidScript = try h.dir.file("mermaid.js").path
        settings.checkMermaid()
        try await settle { !settings.mermaidUnreadable }
        try FileManager.default.removeItem(at: h.dir.path("mermaid.js"))
        settings.checkMermaid()
        try await settle { settings.mermaidUnreadable }
        // There again, with the same path
        try h.dir.file("mermaid.js")
        settings.checkMermaid()
        try await settle { !settings.mermaidUnreadable }
    }

    /// A disk that does not answer keeps a thread for each time it is asked
    @Test func theDiskIsNotAskedAboutMermaidAgainUntilItAnswers() async throws {
        let h = Harness()
        let settings = h.settings()
        let asked = OSAllocatedUnfairLock(initialState: [String]()), goOn = DispatchSemaphore(value: 0)
        func check() {
            settings.checkMermaid { file in
                asked.withLock { $0.append(file.lastPathComponent) }
                if file.lastPathComponent == "stuck.js" { goOn.wait() }
                return false
            }
        }
        settings.mermaidScript = "/tools/stuck.js"
        for _ in 0..<3 { check() }
        // Another file does not wait for that
        settings.mermaidScript = "/tools/other.js"
        check()
        try await settle { settings.mermaidUnreadable }
        #expect(asked.withLock { $0.sorted() } == ["other.js", "stuck.js"])
        // What is said about a file that is no longer chosen does not count
        settings.mermaidScript = ""
        check()
        #expect(!settings.mermaidUnreadable)
        goOn.signal()
        try await Task.sleep(for: .milliseconds(100))
        #expect(!settings.mermaidUnreadable)
    }

    @Test func aChangeMadeToTheFileFromOutsideIsTakenInAndNotWrittenBack() throws {
        let h = Harness()
        let settings = h.settings(fallback: .ja)
        settings.appearance = .dark
        let written = #"{"appearance": "light", "editorFontSize": 18, "language": "en", "previewScripts": "always", "mine": 1}"#
        try h.dir.file("settings.json", written)
        settings.reload()
        #expect(settings.appearance == .light)
        #expect(settings.editorFontSize == 18)
        #expect(settings.language == .en)
        #expect(settings.previewScripts == .always)
        #expect(!settings.previewAllowsNetwork)
        // Reading leaves the file exactly as the other hand wrote it
        #expect(try h.dir.read("settings.json") == written)
        // The system's strings follow a language that came from the file too
        #expect(h.scratch.defaults.persistentDomain(forName: h.scratch.name)?["AppleLanguages"] as? [String] == ["en"])

        // A key that was taken out is the default again; one the app does not know stays when the app writes
        try h.dir.file("settings.json", #"{"editorFontSize": 18, "mine": 1}"#)
        settings.reload()
        #expect(settings.appearance == .system)
        #expect(settings.language == .ja)
        #expect(settings.previewScripts == .ask)
        settings.editorFontSize = 20
        #expect(try h.stored()["mine"] as? Int == 1)
        #expect(try h.stored()["editorFontSize"] as? Double == 20)
        #expect(try h.stored()["appearance"] == nil)
    }

    @Test func aValueThatIsNotASettingIsTheDefault() throws {
        let h = Harness()
        try h.dir.file("settings.json", """
        {"appearance": "blue", "editorFontSize": "big", "language": 3, "previewScripts": "sometimes",
         "previewAllowsNetwork": "yes"}
        """)
        let settings = h.settings(fallback: .ja)
        #expect(settings.appearance == .system)
        #expect(settings.editorFontSize == 13)
        #expect(settings.language == .ja)
        #expect(settings.previewScripts == .ask)
        #expect(!settings.previewAllowsNetwork)
        // Out of range is brought into range
        try h.dir.file("settings.json", #"{"editorFontSize": 4}"#)
        settings.reload()
        #expect(settings.editorFontSize == 8)
    }

    /// The previews stay closed to the network unless the file says a plain `true`
    @Test(arguments: ["1", "\"true\"", "2", "null", "[true]"])
    func onlyAPlainTrueOpensThePreviewsToTheNetwork(value: String) throws {
        let h = Harness()
        try h.dir.file("settings.json", "{\"previewAllowsNetwork\": \(value)}")
        #expect(!h.settings().previewAllowsNetwork)
        try h.dir.file("settings.json", #"{"previewAllowsNetwork": true}"#)
        #expect(h.settings().previewAllowsNetwork)
    }

    /// The guides of the editor show unless the user turned them off, in the window or in the file
    @Test func theIndentationGuidesCanBeTurnedOff() throws {
        let h = Harness()
        let settings = h.settings()
        #expect(settings.indentGuides)
        #expect(Theme.provisional.editor(fontSize: 13, indentGuides: settings.indentGuides).indentGuide != .clear)
        settings.indentGuides = false
        #expect(try h.stored()["indentGuides"] as? Bool == false)
        #expect(!h.settings().indentGuides)
        // Without a color the editor draws none
        #expect(Theme.provisional.editor(fontSize: 13, indentGuides: false).indentGuide == .clear)

        try h.dir.file("settings.json", #"{"indentGuides": true}"#)
        settings.reload()
        #expect(settings.indentGuides)
        try h.dir.file("settings.json", #"{"indentGuides": false}"#)
        settings.reload()
        #expect(!settings.indentGuides)
        // Not a plain yes or no, or not there: they show
        for value in ["0", "\"off\"", "null"] {
            try h.dir.file("settings.json", "{\"indentGuides\": \(value)}")
            settings.reload()
            #expect(settings.indentGuides, "\(value)")
            settings.indentGuides = false
        }
        try h.dir.file("settings.json", "{}")
        settings.reload()
        #expect(settings.indentGuides)

        // Kept in the user defaults where there is no file, and moved into the file with the rest
        let old = AppSettings(defaults: h.scratch.defaults)
        #expect(old.indentGuides)
        old.indentGuides = false
        #expect(!AppSettings(defaults: h.scratch.defaults).indentGuides)
        let other = try TempDir()
        let file = SettingsFile(url: other.path("settings.json"))
        SettingsMigration.run(from: h.scratch.defaults, to: file)
        #expect(!AppSettings(defaults: h.scratch.defaults, file: file).indentGuides)
        #expect(h.scratch.defaults.object(forKey: "indentGuides") == nil)
    }

    /// Prose wraps unless the user chose otherwise, in the window or in the file
    @Test func whichFilesWrapIsKeptAndTakenInLikeTheOthers() throws {
        let h = Harness()
        let settings = h.settings()
        #expect(settings.lineWrap == .text)
        settings.lineWrap = .always
        #expect(try h.stored()["lineWrap"] as? String == "always")
        #expect(h.settings().lineWrap == .always)
        try h.dir.file("settings.json", #"{"lineWrap": "never"}"#)
        settings.reload()
        #expect(settings.lineWrap == .never)
        for value in ["true", "\"on\"", "null"] {
            try h.dir.file("settings.json", "{\"lineWrap\": \(value)}")
            settings.reload()
            #expect(settings.lineWrap == .text, "\(value)")
            settings.lineWrap = .never
        }
    }

    @Test func theSettingForProjectsBehindIsKeptAndTakenInLikeTheOthers() throws {
        let h = Harness()
        let settings = h.settings()
        var changes = 0
        settings.onBackgroundProjectsChanged = { changes += 1 }
        #expect(!settings.backgroundProjects)
        settings.backgroundProjects = true
        #expect(try h.stored()["backgroundProjects"] as? Bool == true)
        #expect(h.settings().backgroundProjects)
        #expect(changes == 1)
        try h.dir.file("settings.json", #"{"backgroundProjects": "yes"}"#)
        settings.reload()
        #expect(!settings.backgroundProjects)
        #expect(changes == 2)
    }

    /// Where the user is asked before git is run. A value that is not known does not open anything.
    @Test func theSettingForGitIsKeptAndTakenInLikeTheOthers() throws {
        let h = Harness()
        let settings = h.settings()
        var changes = 0
        settings.onAskBeforeGitChanged = { changes += 1 }
        #expect(settings.askBeforeGit == .unusual)
        settings.askBeforeGit = .always
        #expect(try h.stored()["askBeforeGit"] as? String == "always")
        #expect(h.settings().askBeforeGit == .always)
        try h.dir.file("settings.json", #"{"askBeforeGit": "never"}"#)
        settings.reload()
        #expect(settings.askBeforeGit == .never && changes == 2)
        for value in ["\"no\"", "false", "0", "null"] {
            settings.askBeforeGit = .never
            try h.dir.file("settings.json", "{\"askBeforeGit\": \(value)}")
            settings.reload()
            #expect(settings.askBeforeGit == .unusual, "\(value)")
        }
    }

    /// With no language chosen any more, the system's strings follow the system again, and so does the app. What the
    /// user chose for the app in the system's settings is in the same place, and is not the app's to take away.
    @Test func aLanguageThatIsChosenNoMoreIsLetGo() throws {
        let h = Harness()
        func pinned() -> [String]? { h.scratch.defaults.persistentDomain(forName: h.scratch.name)?["AppleLanguages"] as? [String] }
        let settings = h.settings(fallback: .ja)
        settings.language = .en
        #expect(pinned() == ["en"])
        try h.dir.file("settings.json", #"{"editorFontSize": 14}"#)
        settings.reload()
        #expect(settings.language == .ja && pinned() == nil)

        // The same while the app was not running
        settings.language = .en
        // The test process has none of its own: this is the system's list, which can be the same as what was pinned
        #expect(AppSettings.preferredLanguages(defaults: h.scratch.defaults) == Locale.preferredLanguages)
        try h.dir.file("settings.json", "{}")
        #expect(h.settings(fallback: .ja).language == .ja && pinned() == nil)

        for chosen in [["fr-FR"], ["en"]] {
            h.scratch.defaults.set(chosen, forKey: "AppleLanguages")
            h.settings(fallback: .ja).reload()
            #expect(pinned() == chosen)
            #expect(AppSettings.preferredLanguages(defaults: h.scratch.defaults) == Locale.preferredLanguages)
        }
    }

    @Test func thePlaceOfMermaidIsKeptAndTakenInLikeTheOthers() throws {
        let h = Harness()
        let settings = h.settings()
        #expect(settings.mermaidFile == nil)
        settings.mermaidScript = "/tools/mermaid.min.js"
        #expect(try h.stored()["mermaidScript"] as? String == "/tools/mermaid.min.js")
        #expect(h.settings().mermaidFile?.path == "/tools/mermaid.min.js")
        try h.dir.file("settings.json", #"{"mermaidScript": "~/mermaid.min.js"}"#)
        settings.reload()
        #expect(settings.mermaidFile?.path == NSHomeDirectory() + "/mermaid.min.js")
        // Not a full path: it would depend on where the app was started
        for value in ["\"mermaid.min.js\"", "\"\"", "true"] {
            try h.dir.file("settings.json", "{\"mermaidScript\": \(value)}")
            settings.reload()
            #expect(settings.mermaidFile == nil, "\(value)")
        }
    }

    @Test func theGitSettingsAreKeptAndTakenInLikeTheOthers() throws {
        let h = Harness()
        let settings = h.settings()
        #expect(!settings.autoFetch)
        #expect(settings.lineBlame)
        settings.autoFetch = true
        settings.lineBlame = false
        #expect(try h.stored()["autoFetch"] as? Bool == true)
        #expect(try h.stored()["lineBlame"] as? Bool == false)
        let again = h.settings()
        #expect(again.autoFetch)
        #expect(!again.lineBlame)
        try h.dir.file("settings.json", #"{"autoFetch": false, "lineBlame": true}"#)
        settings.reload()
        #expect(!settings.autoFetch)
        #expect(settings.lineBlame)
        // Fetching takes a plain true, like the previews' network
        for value in ["1", "\"true\"", "null"] {
            try h.dir.file("settings.json", "{\"autoFetch\": \(value)}")
            settings.reload()
            #expect(!settings.autoFetch, "\(value)")
        }
    }

    @Test func aFileThatCannotBeReadKeepsWhatIsSetAndIsNotWrittenOver() throws {
        let h = Harness()
        let settings = h.settings()
        settings.appearance = .dark
        settings.editorFontSize = 16
        #expect(!settings.fileUnreadable)
        // Somebody is in the middle of writing it
        let half = "{\"appearance\": \"li"
        try h.dir.file("settings.json", half)
        settings.reload()
        #expect(settings.fileUnreadable)
        #expect(settings.appearance == .dark)
        #expect(settings.editorFontSize == 16)
        // A change in the app applies and is not saved: the file is theirs until it can be read
        settings.editorFontSize = 17
        #expect(settings.editorFontSize == 17)
        #expect(try h.dir.read("settings.json") == half)
        #expect(settings.fileUnreadable)
        // At launch it is the same: the defaults show, nothing is written
        let launched = h.settings()
        #expect(launched.fileUnreadable)
        #expect(launched.appearance == .system)
        #expect(try h.dir.read("settings.json") == half)

        try h.dir.file("settings.json", #"{"appearance": "light"}"#)
        settings.reload()
        #expect(!settings.fileUnreadable)
        #expect(settings.appearance == .light)
        #expect(settings.editorFontSize == 13)
    }

    @Test func theShortcutsAreInTheFileAsText() throws {
        let h = Harness()
        let store = KeyBindingStore(defaults: h.scratch.defaults, file: h.file)
        store.set(KeyBinding("s", [.command, .control]), for: .save)
        store.set(nil, for: .quickOpen)
        let stored = try #require(try h.stored()["keyBindings"] as? [String: Any])
        #expect(stored["save"] as? String == "ctrl+cmd+s")
        #expect(stored["quickOpen"] is NSNull)
        #expect(h.scratch.defaults.object(forKey: "keyBindings") == nil)
        let again = KeyBindingStore(defaults: h.scratch.defaults, file: h.file)
        #expect(again.overrides == store.overrides)

        // Changed from outside: taken in, the menus are told, and nothing is told when nothing changed
        var changes = 0
        store.onChange = { changes += 1 }
        try h.dir.file("settings.json", """
        {"keyBindings": {"save": "cmd+shift+s", "goToLine": "f5", "find": null, "noSuchCommand": "cmd+x",
                         "replace": "x", "findNext": 7}, "appearance": "dark"}
        """)
        store.reload()
        #expect(changes == 1)
        #expect(store.binding(for: .save) == KeyBinding("s", [.command, .shift]))
        #expect(store.command(for: KeyBinding("s", [.command, .shift])) == .save)
        #expect(store.binding(for: .goToLine) == KeyBinding("f5", []))
        #expect(store.binding(for: .find) == nil)
        // What is not a command or not a shortcut leaves the default
        #expect(store.binding(for: .replace) == CommandID.replace.defaultBinding)
        #expect(store.binding(for: .findNext) == CommandID.findNext.defaultBinding)
        #expect(Set(store.overrides.keys) == ["save", "goToLine", "find"])
        store.reload()
        #expect(changes == 1)
        // The app's own change keeps the other keys of the file
        store.reset(.find)
        #expect(try h.stored()["appearance"] as? String == "dark")
        #expect((try h.stored()["keyBindings"] as? [String: Any])?.keys.sorted() == ["goToLine", "save"])
        // The key taken out of the file: every command has its default again
        try h.dir.file("settings.json", #"{"appearance": "dark"}"#)
        store.reload()
        #expect(store.overrides.isEmpty)
    }

    /// The shortcuts are one key of the file, written as a whole. A shortcut somebody changed in the file a
    /// moment ago, which the app has not taken in yet, must not be written back as it was read earlier.
    @Test func aChangedShortcutIsAddedToTheShortcutsTheFileHasNow() throws {
        let h = Harness()
        let store = KeyBindingStore(defaults: h.scratch.defaults, file: h.file)
        store.set(KeyBinding("s", [.command, .control]), for: .save)
        // Changed from outside, and no `reload` yet
        try h.dir.file("settings.json", #"{"keyBindings": {"save": "ctrl+cmd+s", "showSearch": "opt+cmd+f", "find": null}}"#)

        store.set(KeyBinding("g", [.command, .option]), for: .goToLine)
        let stored = try #require(try h.stored()["keyBindings"] as? [String: Any])
        #expect(stored["showSearch"] as? String == "opt+cmd+f")
        #expect(stored["find"] is NSNull)
        #expect(stored["save"] as? String == "ctrl+cmd+s")
        #expect(stored["goToLine"] as? String == "opt+cmd+g")
        #expect(store.binding(for: .showSearch) == KeyBinding("f", [.command, .option]))

        try h.dir.file("settings.json", #"{"keyBindings": {"showSearch": "opt+cmd+f", "goToLine": "opt+cmd+g", "replace": "ctrl+cmd+r"}}"#)
        store.reset(.goToLine)
        #expect((try h.stored()["keyBindings"] as? [String: Any])?.keys.sorted() == ["replace", "showSearch"])
    }

    @Test func aShortcutIsWrittenAndReadAsText() {
        #expect(KeyBinding("p", [.command, .shift]).text == "shift+cmd+p")
        #expect(KeyBinding("up", [.command, .option]).text == "opt+cmd+up")
        #expect(KeyBinding("f5", []).text == "f5")
        #expect(KeyBinding("+").text == "cmd++")
        for binding in CommandID.allCases.compactMap(\.defaultBinding) {
            #expect(KeyBinding(text: binding.text) == binding, "\(binding.text)")
        }
        #expect(KeyBinding(text: "Command+Shift+P") == KeyBinding("p", [.command, .shift]))
        #expect(KeyBinding(text: "alt+control+PageUp") == KeyBinding("pageUp", [.option, .control]))
        #expect(KeyBinding(text: "cmd++") == KeyBinding("+"))
        #expect(KeyBinding(text: "F12") == KeyBinding("f12", []))
        // Not a shortcut: no key, an unknown key or modifier, or a key that would be typed
        for text in ["", "cmd+", "cmd", "p", "shift+p", "cmd+enter", "hyper+p", "cmd+pp", "f13", "+"] {
            #expect(KeyBinding(text: text) == nil, "\(text)")
        }
    }

    /// The first launch with a settings file: what was in the user defaults moves into the file, all of it
    @Test func theSettingsOfTheUserDefaultsMoveIntoTheFileOnce() throws {
        let h = Harness()
        let old = AppSettings(defaults: h.scratch.defaults)
        old.appearance = .dark
        old.editorFontSize = 15
        old.previewScripts = .always
        old.previewAllowsNetwork = true
        old.language = .ja
        let oldKeys = KeyBindingStore(defaults: h.scratch.defaults)
        oldKeys.set(KeyBinding("s", [.command, .control]), for: .save)
        oldKeys.set(nil, for: .quickOpen)

        SettingsMigration.run(from: h.scratch.defaults, to: h.file)
        let settings = h.settings()
        #expect(settings.appearance == .dark)
        #expect(settings.editorFontSize == 15)
        #expect(settings.previewScripts == .always)
        #expect(settings.previewAllowsNetwork)
        #expect(settings.language == .ja)
        let keys = KeyBindingStore(defaults: h.scratch.defaults, file: h.file)
        #expect(keys.overrides == oldKeys.overrides)
        // In one place from now on
        let domain = h.scratch.defaults.persistentDomain(forName: h.scratch.name) ?? [:]
        #expect(Set(domain.keys) == ["AppleLanguages", "pinnedLanguage"])

        // Nothing old is left: another launch changes nothing
        let before = try h.dir.read("settings.json")
        SettingsMigration.run(from: h.scratch.defaults, to: h.file)
        #expect(try h.dir.read("settings.json") == before)
        // What the file says stays, whatever turns up in the user defaults later; the stray key goes
        h.scratch.defaults.set("light", forKey: "appearance")
        SettingsMigration.run(from: h.scratch.defaults, to: h.file)
        #expect(try h.dir.read("settings.json") == before)
        #expect(h.scratch.defaults.object(forKey: "appearance") == nil)
    }

    /// Somebody made the file before the app first ran with one (to set one thing). The settings the app
    /// had are not lost for that: what the file does not say comes from them.
    @Test func aFileMadeBeforeTheFirstLaunchStillTakesInTheOldSettings() throws {
        let h = Harness()
        let old = AppSettings(defaults: h.scratch.defaults)
        old.appearance = .dark
        old.editorFontSize = 15
        old.language = .ja
        KeyBindingStore(defaults: h.scratch.defaults).set(nil, for: .quickOpen)
        let made = #"{"editorFontSize": 20, "mine": true}"#
        try h.dir.file("settings.json", made)

        SettingsMigration.run(from: h.scratch.defaults, to: h.file)
        let settings = h.settings()
        #expect(settings.editorFontSize == 20)
        #expect(settings.appearance == .dark)
        #expect(settings.language == .ja)
        #expect(KeyBindingStore(defaults: h.scratch.defaults, file: h.file).binding(for: .quickOpen) == nil)
        let stored = try h.stored()
        #expect(stored["mine"] as? Bool == true)
        // Only what was set before is brought over: the rest is not there and counts as the default
        #expect(Set(stored.keys) == ["appearance", "editorFontSize", "keyBindings", "language", "mine"])
        let domain = h.scratch.defaults.persistentDomain(forName: h.scratch.name) ?? [:]
        #expect(Set(domain.keys) == ["AppleLanguages", "pinnedLanguage"])

        // A file that cannot be read: the old settings wait in the user defaults
        let other = Harness()
        AppSettings(defaults: other.scratch.defaults).appearance = .dark
        try other.dir.file("settings.json", "{ half")
        SettingsMigration.run(from: other.scratch.defaults, to: other.file)
        #expect(other.scratch.defaults.string(forKey: "appearance") == "dark")
        #expect(try other.dir.read("settings.json") == "{ half")
    }

    @Test func aFirstLaunchWritesTheDefaultsSoThatTheKeysCanBeSeen() throws {
        let h = Harness()
        SettingsMigration.run(from: h.scratch.defaults, to: h.file)
        let stored = try h.stored()
        #expect(Set(stored.keys) == ["appearance", "askBeforeGit", "autoFetch", "backgroundProjects", "editorFontSize", "indentGuides",
                                     "keyBindings", "lineBlame", "lineWrap", "mermaidScript", "previewAllowsNetwork",
                                     "previewScripts"])
        #expect(stored["backgroundProjects"] as? Bool == false)
        // The app does not go out to a remote by itself unless the user says so; the note on the line is on
        #expect(stored["autoFetch"] as? Bool == false)
        #expect(stored["lineBlame"] as? Bool == true)
        #expect(stored["appearance"] as? String == "system")
        #expect(stored["indentGuides"] as? Bool == true)
        #expect((stored["keyBindings"] as? [String: Any])?.isEmpty == true)
        // No language was ever chosen: none is written, and the app goes on following the system's
        #expect(h.settings(fallback: .ja).language == .ja)
    }

    @Test func aFileThatCannotBeWrittenLeavesTheUserDefaultsAsTheyAre() throws {
        let h = Harness()
        AppSettings(defaults: h.scratch.defaults).appearance = .dark
        // A folder where the file should be: it cannot be written
        try h.dir.folder("blocked/settings.json")
        let blocked = SettingsFile(url: h.dir.path("blocked/settings.json"))
        SettingsMigration.run(from: h.scratch.defaults, to: blocked)
        #expect(h.scratch.defaults.string(forKey: "appearance") == "dark")
    }

    /// The file is saved by replacing it (an editor, a script), and the folder's watcher still tells
    @Test func theWatcherOfTheFolderTellsWhenTheFileIsReplaced() async throws {
        let h = Harness()
        let settings = h.settings()
        settings.appearance = .dark
        let watcher = FileWatcher(paths: [h.dir.url.path]) { _ in settings.reload() }
        defer { watcher.stop() }
        try await Task.sleep(for: .milliseconds(300))
        try Data(#"{"appearance": "light"}"#.utf8).write(to: h.dir.path("settings.json"), options: .atomic)
        try await settle { settings.appearance == .light }
        try Data(#"{"editorFontSize": 21}"#.utf8).write(to: h.dir.path("settings.json"), options: .atomic)
        try await settle { settings.editorFontSize == 21 }
        #expect(settings.appearance == .system)
    }
}
