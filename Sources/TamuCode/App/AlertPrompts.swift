import AppKit
import TamuCore

/// Asks the workspace's questions with the system's modal alerts and the open panel.
@MainActor
final class AlertPrompts: WorkspacePrompts {
    private let settings: AppSettings

    init(settings: AppSettings) { self.settings = settings }

    private func text(_ key: L10nKey) -> String { L10n.string(key, settings.language) }

    func askToSave(_ tab: Tab) -> SaveChoice {
        let alert = NSAlert()
        alert.messageText = String(format: text(.saveChangesTitle), tab.name)
        alert.informativeText = text(.saveChangesMessage)
        alert.addButton(withTitle: text(.save))
        alert.addButton(withTitle: text(.dontSave))
        alert.addButton(withTitle: text(.cancel))
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .save
        case .alertSecondButtonReturn: return .discard
        default: return .cancel
        }
    }

    func askToSaveBeforeOpening(_ tab: Tab) -> OpenChoice {
        let alert = NSAlert()
        alert.messageText = String(format: text(.saveBeforeOpeningTitle), tab.name)
        alert.informativeText = text(.saveBeforeOpeningMessage)
        alert.addButton(withTitle: text(.saveAndOpen))
        alert.addButton(withTitle: text(.openWithoutSaving))
        alert.addButton(withTitle: text(.cancel))
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .save
        case .alertSecondButtonReturn: return .openAsOnDisk
        default: return .cancel
        }
    }

    func confirmOverwrite(_ tab: Tab) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(format: text(.conflictTitle), tab.name)
        alert.informativeText = text(.conflictMessage)
        alert.addButton(withTitle: text(.overwrite))
        alert.addButton(withTitle: text(.cancel))
        return alert.runModal() == .alertFirstButtonReturn
    }

    func confirmSaveAsUTF8(_ tab: Tab) -> Bool {
        let alert = NSAlert()
        alert.messageText = String(format: text(.cannotEncodeTitle), tab.name, tab.document?.encoding.displayName ?? "")
        alert.informativeText = text(.cannotEncodeMessage)
        alert.addButton(withTitle: text(.saveAsUTF8))
        alert.addButton(withTitle: text(.cancel))
        return alert.runModal() == .alertFirstButtonReturn
    }

    func confirmSwitch(of repository: String, to branch: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = String(format: text(.switchRepositoryTitle), repository, branch)
        alert.informativeText = text(.switchRepositoryMessage)
        alert.addButton(withTitle: text(.switchRepository))
        alert.addButton(withTitle: text(.cancel))
        return alert.runModal() == .alertFirstButtonReturn
    }

    func confirmSaveDuringSwitch(to branch: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(format: text(.saveDuringSwitchTitle), branch)
        alert.informativeText = text(.saveDuringSwitchMessage)
        // Waiting comes first: Return must not pick the answer that can lose what is saved
        alert.addButton(withTitle: text(.saveAfterSwitch))
        alert.addButton(withTitle: text(.saveNow))
        return alert.runModal() == .alertSecondButtonReturn
    }

    func report(_ problem: WorkspaceProblem) {
        let alert = NSAlert()
        switch problem {
        case .saveFailed(let name, let reason):
            alert.messageText = String(format: text(.saveFailed), name)
            alert.informativeText = reason
        case .reloadFailed(let name):
            alert.messageText = String(format: text(.reloadFailedTitle), name)
            alert.informativeText = text(.reloadFailedMessage)
        case .invalidName(let name):
            alert.messageText = String(format: text(.invalidNameTitle), name)
            alert.informativeText = text(.invalidNameMessage)
        case .nameTaken(let name):
            alert.messageText = String(format: text(.nameTakenTitle), name)
        case .movedIntoItself(let name):
            alert.messageText = String(format: text(.movedIntoItselfTitle), name)
        case .fileOperationFailed(let name, let reason):
            alert.messageText = String(format: text(.fileOperationFailed), name)
            alert.informativeText = reason
        case .noDefaultApp(let name):
            alert.messageText = String(format: text(.noDefaultAppTitle), name)
            alert.informativeText = text(.noDefaultAppMessage)
        case .changedFileMissing(let name):
            alert.messageText = String(format: text(.changedFileMissingTitle), name)
            alert.informativeText = text(.changedFileMissingMessage)
        case .projectUnreadable(let name):
            alert.messageText = String(format: text(.projectUnreadableTitle), name)
            alert.informativeText = text(.projectUnreadableMessage)
        case .unsavedEditsInOtherProject(let branch, let project):
            alert.messageText = String(format: text(.unsavedInProjectBeforeSwitchTitle), branch, project)
            alert.informativeText = text(.unsavedBeforeSwitchMessage)
        case .unsavedEditsBeforeSwitch(let branch):
            alert.messageText = String(format: text(.unsavedBeforeSwitchTitle), branch)
            alert.informativeText = text(.unsavedBeforeSwitchMessage)
        case .branchSwitchFailed(let branch, let reason):
            alert.messageText = String(format: text(.branchSwitchFailed), branch)
            alert.informativeText = text(.branchMayBeSwitched) + "\n\n" + reason
        case .otherRepositoryAtSwitch(let branch):
            alert.messageText = String(format: text(.branchNotSwitched), branch)
            alert.informativeText = text(.otherRepositoryAtSwitch)
        case .gitNotAllowedAtSwitch(let branch):
            alert.messageText = String(format: text(.branchNotSwitched), branch)
            alert.informativeText = text(.gitNotAllowedAtSwitch)
        }
        alert.runModal()
    }

    func chooseFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }
}
