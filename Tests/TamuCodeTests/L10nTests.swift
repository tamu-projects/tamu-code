import Testing
import TamuCore

@Suite struct L10nTests {
    @Test func everyLanguageTranslatesEveryKey() {
        for language in AppLanguage.allCases {
            let missing = L10nKey.allCases.filter { L10n.tables[language]?[$0] == nil }
            #expect(missing.isEmpty, "\(language): \(missing)")
        }
    }

    @Test func stringFollowsTheLanguage() {
        #expect(L10n.string(.save, .en) == "Save")
        #expect(L10n.string(.save, .ja) == "保存")
    }

    @Test func theSystemsFirstKnownLanguageIsPreferred() {
        #expect(AppLanguage.preferred(from: ["ja-JP", "en-US"]) == .ja)
        #expect(AppLanguage.preferred(from: ["fr-FR", "ja", "en"]) == .ja)
        #expect(AppLanguage.preferred(from: ["en_GB"]) == .en)
        #expect(AppLanguage.preferred(from: ["fr-FR"]) == .en)
        #expect(AppLanguage.preferred(from: []) == .en)
    }

    @Test func everyLanguageTitlesEveryCommand() {
        for language in AppLanguage.allCases {
            let missing = CommandID.allCases.filter { L10n.commandTitles[language]?[$0] == nil }
            #expect(missing.isEmpty, "\(language): \(missing)")
        }
        #expect(L10n.title(.quickOpen, .en) == "Go to File…")
        #expect(L10n.title(.quickOpen, .ja) == "ファイルに移動…")
    }
}
