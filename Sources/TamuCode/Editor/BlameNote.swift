import Foundation
import TamuCore

/// The words of the note after the current line: who last changed it, how long ago, and the summary of the
/// commit. A line that is in no commit yet says so.
enum BlameNote {
    static func text(for commit: Blame.Commit, in language: AppLanguage, now: Date = Date()) -> String {
        if commit.isUncommitted { return L10n.string(.blameUncommitted, language) }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: language.rawValue)
        formatter.unitsStyle = .full
        let when = formatter.localizedString(for: commit.date, relativeTo: now)
        return [commit.author + ", " + when, commit.summary].filter { !$0.isEmpty }.joined(separator: " • ")
    }
}
