import Foundation

/// The UI language. It is switched at run time by an in-app setting, not by the system's .lproj selection.
package enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case en, ja
    package var id: String { rawValue }
    package var displayName: String {
        switch self {
        case .en: "English"
        case .ja: "日本語"
        }
    }

    /// The first of the user's languages (as in `Locale.preferredLanguages`: "ja-JP", "en-US") that the app
    /// has; English when it has none of them
    package static func preferred(from languages: [String]) -> AppLanguage {
        for language in languages {
            let code = language.prefix { $0 != "-" && $0 != "_" }.lowercased()
            if let match = AppLanguage(rawValue: code) { return match }
        }
        return .en
    }
}

/// Translation keys. For a new string, add a case here and its translation to every language in `L10n.tables`.
/// Command titles are kept apart, in `L10n.commandTitles`.
package enum L10nKey: String, CaseIterable, Sendable {
    case explorer, sourceControl, search, settings, general, keyboardShortcuts
    case openFolder, noFolderOpened, noFileSelected
    // Projects: the tab of files without a folder, a folder that cannot be read, and the setting
    case noFolder, projectUnreadableTitle, projectUnreadableMessage, projects, backgroundProjects, backgroundProjectsHint
    // The menu of a project's tab
    case moveToNewWindow, moveToWindow
    case commitGraph, notARepository
    case changes, noChanges, loading, diffEmpty, diffFailed, diffTruncated
    // When Git is unavailable
    case gitMissing, gitMissingDetail, checkAgain
    case gitAskTitle, gitAskUnusual, gitAskAlways, gitAskAdvice, allowGit, gitUnreadable
    case theme, language, fontSize, indentGuides, zoomIn, zoomOut, resetZoom
    // Settings: which files wrap their long lines
    case lineWrap, lineWrapText, lineWrapAlways, lineWrapNever
    // Settings: light or dark, and what previews may do
    case themeSystem, themeLight, themeDark, languageHint
    case previews, previewScripts, scriptsAsk, scriptsAlways, scriptsNever, previewNetwork, previewNetworkHint
    case mermaid, mermaidNone, mermaidChoose, mermaidMissing, mermaidHint
    // Saving and closing
    case saveChangesTitle, saveChangesMessage, save, dontSave, cancel
    case cannotEncodeTitle, cannotEncodeMessage, saveAsUTF8, saveFailed
    // Files and folders of the file tree
    case newFile, newFolder, rename, moveToTrash, revealInFinder, copyPath, copyRelativePath
    case invalidNameTitle, invalidNameMessage, nameTakenTitle, movedIntoItselfTitle, fileOperationFailed
    // Opening a file in another app
    case openInDefaultApp, saveBeforeOpeningTitle, saveBeforeOpeningMessage, saveAndOpen, openWithoutSaving
    case noDefaultAppTitle, noDefaultAppMessage
    // From the changes in git to the file
    case openChangedFile, changedFileMissingTitle, changedFileMissingMessage
    // Git: the menu of a commit, the branches, the note on the current line, fetching
    case copyCommitHash, copyShortHash, copyCommitSubject, branchesWithCommit, tags, switchToBranch
    case branches, remoteBranches, unsavedBeforeSwitchTitle, unsavedBeforeSwitchMessage, branchSwitchFailed, branchMayBeSwitched, branchNotSwitched
    case unsavedInProjectBeforeSwitchTitle
    case switchRepositoryTitle, switchRepositoryMessage, switchRepository, otherRepositoryAtSwitch, gitNotAllowedAtSwitch
    case saveDuringSwitchTitle, saveDuringSwitchMessage, saveNow, saveAfterSwitch
    case askBeforeGit, askBeforeGitUnusual, askBeforeGitAlways, askBeforeGitNever, askBeforeGitHint, allowedGit, forgetAllowedGit
    case blameUncommitted, gitSettings, lineBlame, autoFetch, autoFetchHint, changedFilesCount
    // Settings: the file they are kept in
    case settingsFileHint, settingsFileUnreadable
    // Settings: the user's own icons
    case icons, iconRules, iconKindFileName, iconKindExtension, iconKindFolder, iconNamePlaceholder
    case iconChooseImage, iconChooseOpenImage, iconAdd, iconRemove, iconRulesHint
    case iconPack, iconPackImport, iconPackHint, iconPackCount, iconSkipped
    case iconInvalidName, iconNotAnImage, iconTooLarge, iconNoIcons, iconFailed, iconUnreadableIndex
    // Changes made outside the app
    case changedOnDisk, deletedOnDisk, reload, keepMine
    case conflictTitle, conflictMessage, overwrite, reloadFailedTitle, reloadFailedMessage
    // Content
    case binaryFile, fileTooLarge, unreadableFile
    // Previews
    case tableTruncated, scriptsOff, scriptsOn, allowScripts, stopScripts
    // Status bar
    case lineColumn, spaces, tabIndent, saveWithEncoding, reopenWithEncoding, lineEndingMenu
    // Search
    case searchPlaceholder, matchCase, matchWholeWord, useRegex, noResults, resultsSummary, resultsTruncated, searching
    case largeFilesSkipped
    // Palette
    case quickOpenPlaceholder, goToLinePrompt, noMatchingFiles, noMatchingCommands, indexing, quickOpenTruncated
    // Shortcut settings
    case shortcutFilter, pressKeys, recordHint, resetAll, resetToDefault, conflictWith, notAssigned
    // Welcome
    case welcomeQuickOpen, welcomeCommandPalette, welcomeOpenFolder
    // Menus
    case menuSelection, menuGo, menuFile, menuEdit, menuView
}

package enum L10n {
    package static let tables: [AppLanguage: [L10nKey: String]] = [
        .en: [
            .explorer: "Explorer", .sourceControl: "Source Control", .search: "Search",
            .settings: "Settings", .general: "General", .keyboardShortcuts: "Shortcuts",
            .openFolder: "Open Folder…", .noFolderOpened: "No folder opened", .noFileSelected: "Select a file to view",
            .noFolder: "No Folder",
            .moveToNewWindow: "Move to New Window", .moveToWindow: "Move to the Window of “%@”",
            .projectUnreadableTitle: "The folder “%@” can’t be opened.",
            .projectUnreadableMessage: "It may have been moved or deleted, or it is on a disk that is not connected.",
            .projects: "Projects", .backgroundProjects: "Keep projects that are not in front up to date",
            .backgroundProjectsHint: "On: changes on disk and in Git are followed in every project you have shown since the app was opened, and the tabs carry the number of changed files. Off: a project catches up when you come back to it. Your open files and unsaved changes stay either way.",
            .commitGraph: "Commit Graph", .notARepository: "Not a Git repository",
            .changes: "Changes", .noChanges: "No changes", .loading: "Loading…",
            .diffEmpty: "No differences", .diffFailed: "The diff could not be read",
            .diffTruncated: "The diff is long. The rest is not shown.",
            .gitMissing: "No usable Git was found",
            .gitMissingDetail: "The commit graph and change markers need Git 2.45.1 or later. Install or update Apple’s Command Line Developer Tools, which include Git.",
            .checkAgain: "Check Again",
            .gitAskTitle: "Git is off in this repository",
            .gitAskUnusual: "It has settings, hooks or links of its own that could run commands on this Mac or change files outside it:",
            .gitAskAlways: "The settings of a repository can run commands on this Mac.",
            .gitAskAdvice: "Allow Git only if you trust where the folder came from. It then stays allowed in this repository, whatever its settings become; you can take that back in the settings. Files can be viewed and edited either way.",
            .allowGit: "Allow Git",
            .gitUnreadable: "Git is off here, because the settings or files of the repository could not be checked.",
            .askBeforeGit: "Ask before using Git in a repository",
            .askBeforeGitUnusual: "If its settings could run commands", .askBeforeGitAlways: "The first time",
            .askBeforeGitNever: "Never",
            .askBeforeGitHint: "A folder from somebody else can bring Git settings that run commands as soon as it is opened. With “Never”, they run without a question.",
            .allowedGit: "Repositories you have allowed", .forgetAllowedGit: "Revoke All",
            .theme: "Color Theme", .language: "Language", .fontSize: "Font Size",
            .indentGuides: "Show indentation guides",
            .lineWrap: "Wrap long lines", .lineWrapText: "In text (Markdown, LaTeX, Typst, plain text)", .lineWrapAlways: "In every file",
            .lineWrapNever: "Never",
            .zoomIn: "Increase Font Size", .zoomOut: "Decrease Font Size", .resetZoom: "Reset Font Size",
            .themeSystem: "Match System", .themeLight: "Light", .themeDark: "Dark",
            .languageHint: "Some menus (Window, Help and the standard items) change the next time the app is opened.",
            .previews: "Previews", .previewScripts: "Scripts in HTML previews",
            .scriptsAsk: "Off until allowed in a preview", .scriptsAlways: "Always run", .scriptsNever: "Never run",
            .previewNetwork: "Let previews load from the network",
            .previewNetworkHint: "Off: HTML and Markdown previews read only files in the opened folder.",
            .mermaid: "Mermaid Diagrams", .mermaidNone: "No file chosen", .mermaidChoose: "Choose File…",
            .mermaidMissing: "The file cannot be read. Diagrams are shown as code.",
            .mermaidHint: "Draws the diagrams in Markdown previews. Tamu Code does not come with Mermaid: download mermaid.min.js once and choose it here. https://cdn.jsdelivr.net/npm/mermaid/dist/mermaid.min.js",
            .saveChangesTitle: "Do you want to save the changes you made to “%@”?",
            .saveChangesMessage: "Your changes will be lost if you don’t save them.",
            .save: "Save", .dontSave: "Don’t Save", .cancel: "Cancel",
            .cannotEncodeTitle: "“%@” can’t be saved as %@.",
            .cannotEncodeMessage: "Some characters can’t be represented in this encoding.",
            .saveAsUTF8: "Save as UTF-8", .saveFailed: "Could not save “%@”.",
            .newFile: "New File", .newFolder: "New Folder", .rename: "Rename", .moveToTrash: "Move to Trash",
            .revealInFinder: "Reveal in Finder", .copyPath: "Copy Path", .copyRelativePath: "Copy Relative Path",
            .movedIntoItselfTitle: "“%@” can’t be moved into itself.",
            .invalidNameTitle: "“%@” can’t be used as a name.",
            .invalidNameMessage: "A name can’t be empty or contain a slash.",
            .nameTakenTitle: "The name “%@” is already taken in this folder.",
            .fileOperationFailed: "The operation on “%@” couldn’t be completed.",
            .openInDefaultApp: "Open in Default App",
            .saveBeforeOpeningTitle: "Do you want to save the changes you made to “%@” before opening it?",
            .saveBeforeOpeningMessage: "The other app opens the file as it is on disk. If you don’t save, your changes stay in this tab.",
            .saveAndOpen: "Save and Open", .openWithoutSaving: "Open Without Saving",
            .openChangedFile: "Open File",
            .changedFileMissingTitle: "“%@” can’t be opened.",
            .changedFileMissingMessage: "It may have been moved, renamed or deleted since, you may not have permission to read it, or it is the folder of a submodule.",
            .noDefaultAppTitle: "No app is set to open “%@”.",
            .noDefaultAppMessage: "You can choose one in Finder: select the file, choose File > Get Info, and look under “Open with”.",
            .copyCommitHash: "Copy Commit Hash", .copyShortHash: "Copy Short Hash", .copyCommitSubject: "Copy Subject",
            .branchesWithCommit: "Branches with This Commit (Click to Copy)", .tags: "Tags",
            .switchToBranch: "Switch to “%@”",
            .branches: "Branches", .remoteBranches: "Remote Branches",
            .unsavedBeforeSwitchTitle: "Save your changes before switching to “%@”.",
            .unsavedInProjectBeforeSwitchTitle: "Save your changes in the project “%2$@” before switching to “%1$@”.",
            .unsavedBeforeSwitchMessage: "Switching changes the files on disk, and git does not know of edits that are only in the editor. Nothing was switched.",
            .branchSwitchFailed: "Git reported an error while switching to “%@”.",
            .branchMayBeSwitched: "The branch may have been switched all the same. The bar at the bottom of the window shows the current one.",
            .switchRepositoryTitle: "Switch all of “%1$@” to “%2$@”?",
            .switchRepositoryMessage: "The open folder is only a part of this repository. Files outside the folder change too.",
            .switchRepository: "Switch",
            .branchNotSwitched: "“%@” was not switched to.",
            .otherRepositoryAtSwitch: "The repository the open folder belongs to has changed.",
            .gitNotAllowedAtSwitch: "Something in the repository has to be checked first. The Source Control panel says what it is.",
            .saveDuringSwitchTitle: "git is still switching to “%@”.",
            .saveDuringSwitchMessage: "If you save now and git writes the same file afterwards, what you saved is lost. If you save when git is done, a tab you were closing stays open.",
            .saveNow: "Save Now", .saveAfterSwitch: "Save When Done",
            .blameUncommitted: "Not committed yet", .gitSettings: "Git", .changedFilesCount: "%d changed",
            .lineBlame: "Show who last changed the current line",
            .autoFetch: "Fetch from the remote automatically",
            .autoFetchHint: "Every 3 minutes, without ever asking for a password. Off: the app does not contact the remote by itself.",
            .settingsFileHint: "These settings and the shortcuts are kept in %@. A change made to that file applies at once.",
            .settingsFileUnreadable: "%@ can’t be read as JSON. Changes made here are not saved until the file is fixed.",
            .icons: "Icons", .iconRules: "Your Icons", .iconKindFileName: "File Name", .iconKindExtension: "Extension",
            .iconKindFolder: "Folder Name", .iconNamePlaceholder: "Name (py, Dockerfile, src)",
            .iconChooseImage: "Choose Image…", .iconChooseOpenImage: "Image When Open…", .iconAdd: "Add",
            .iconRemove: "Remove",
            .iconRulesHint: "The image (SVG or PNG, up to 1 MB) is copied into the app, so the file you chose can be moved or deleted afterwards. For the same name, your own choice comes before the icon set; a longer match (test.ts, or a whole file name) comes before a shorter one (ts).",
            .iconPack: "Icon Set", .iconPackImport: "Import from Folder…",
            .iconPackHint: "Choose the folder of a VS Code icon theme, or a folder of images named after what they stand for (py.svg, folder-src.svg, folder-src-open.svg). A new set replaces the one before.",
            .iconPackCount: "%d images",
            .iconSkipped: "%d images were not taken (missing, outside the folder, not SVG or PNG, or too large).",
            .iconInvalidName: "That name can’t be used.", .iconNotAnImage: "“%@” is not an SVG or PNG image.",
            .iconTooLarge: "“%@” is larger than 1 MB.", .iconNoIcons: "No images were found in that folder.",
            .iconFailed: "The icons couldn’t be saved: %@",
            .iconUnreadableIndex: "The list of saved icons can’t be read, so nothing was changed. The images that were saved are still in the app’s folder in Application Support.",
            .changedOnDisk: "This file has been changed on disk.", .deletedOnDisk: "This file has been deleted on disk.",
            .reload: "Reload", .keepMine: "Keep My Version",
            .conflictTitle: "“%@” has been changed on disk since it was opened.",
            .conflictMessage: "Overwriting will replace the version on disk with your changes.",
            .overwrite: "Overwrite",
            .reloadFailedTitle: "“%@” can’t be reloaded.",
            .reloadFailedMessage: "The file on disk is no longer a readable text file. Your changes have been kept.",
            .binaryFile: "This file is binary and can’t be displayed.",
            .fileTooLarge: "This file is too large to open.", .unreadableFile: "This file can’t be read.",
            .tableTruncated: "Part of this table is not shown: the preview stops at %1$d rows and %2$d columns.",
            .scriptsOff: "Scripts are off in this preview.", .scriptsOn: "Scripts are running in this preview.",
            .allowScripts: "Allow Scripts", .stopScripts: "Stop Scripts",
            .lineColumn: "Ln %d, Col %d", .spaces: "Spaces: %d", .tabIndent: "Tabs",
            .saveWithEncoding: "Save with Encoding", .reopenWithEncoding: "Reopen with Encoding",
            .lineEndingMenu: "Line Ending",
            .searchPlaceholder: "Search", .matchCase: "Match Case", .matchWholeWord: "Match Whole Word",
            .useRegex: "Use Regular Expression", .noResults: "No results found.",
            .resultsSummary: "%d results in %d files", .resultsTruncated: "Showing the first %d results.",
            .searching: "Searching…",
            .largeFilesSkipped: "Not searched: %1$d file(s) larger than %2$d MB.",
            .quickOpenPlaceholder: "Search files by name (> for commands, : for line)",
            .goToLinePrompt: "Type a line number between 1 and %d",
            .noMatchingFiles: "No matching files", .noMatchingCommands: "No matching commands",
            .indexing: "Indexing files…",
            .quickOpenTruncated: "Too many files: only the first %@ can be found here.",
            .shortcutFilter: "Filter commands", .pressKeys: "Press keys…",
            .recordHint: "Click a shortcut and press the new keys. Esc cancels, Delete removes it.",
            .resetAll: "Reset All", .resetToDefault: "Reset to Default", .conflictWith: "Also used by: %@",
            .notAssigned: "—",
            .welcomeQuickOpen: "Go to File", .welcomeCommandPalette: "Show All Commands",
            .welcomeOpenFolder: "Open Folder",
            .menuSelection: "Selection", .menuGo: "Go", .menuFile: "File", .menuEdit: "Edit", .menuView: "View",
        ],
        .ja: [
            .explorer: "エクスプローラー", .sourceControl: "ソース管理", .search: "検索",
            .settings: "設定", .general: "一般", .keyboardShortcuts: "ショートカット",
            .openFolder: "フォルダーを開く…", .noFolderOpened: "フォルダーが開かれていません",
            .noFileSelected: "ファイルを選択してください",
            .noFolder: "フォルダーなし",
            .moveToNewWindow: "別ウィンドウに移す", .moveToWindow: "“%@” のウィンドウに移す",
            .projectUnreadableTitle: "フォルダー “%@” を開けません。",
            .projectUnreadableMessage: "移動または削除されたか、接続されていないディスクにある可能性があります。",
            .projects: "プロジェクト", .backgroundProjects: "表に出ていないプロジェクトも最新に保つ",
            .backgroundProjectsHint: "オンのとき、アプリを開いてから一度でも表示したプロジェクトは、表に出ていなくてもディスクと Git の変更に追従し、タブに変更ファイルの数を出します。オフのときは、戻ったときにまとめて最新にします。開いているファイルと未保存の変更は、どちらでも残ります。",
            .commitGraph: "コミットグラフ", .notARepository: "Git リポジトリではありません",
            .changes: "変更", .noChanges: "変更はありません", .loading: "読み込み中…",
            .diffEmpty: "差分はありません", .diffFailed: "差分を取得できませんでした",
            .diffTruncated: "差分が長いため、続きは表示していません。",
            .gitMissing: "使える Git が見つかりません",
            .gitMissingDetail: "コミットグラフと変更マーカーには、Git 2.45.1 以降が必要です。Git を含む Apple のコマンドライン デベロッパツールを、インストールするか更新してください。",
            .checkAgain: "再確認",
            .gitAskTitle: "このリポジトリでは Git を止めています",
            .gitAskUnusual: "コマンドを実行したり、外のファイルを書き換えたりしうる設定・フック・リンクが、リポジトリの中にあります。",
            .gitAskAlways: "リポジトリの設定は、この Mac でコマンドを実行できます。",
            .gitAskAdvice: "フォルダーの入手元を信頼できるときだけ、許可してください。許可はこのリポジトリに残り、後から変わった設定にも及びます。取り消しは、アプリの設定からできます。許可しなくても、ファイルの閲覧と編集はできます。",
            .gitUnreadable: "リポジトリの設定かファイルを確認できなかったため、Git を止めています。",
            .allowGit: "Git を許可",
            .askBeforeGit: "リポジトリで Git を使う前の確認",
            .askBeforeGitUnusual: "コマンドを実行しうる設定があるとき", .askBeforeGitAlways: "初めて開くとき",
            .askBeforeGitNever: "確認しない",
            .askBeforeGitHint: "ほかの人から受け取ったフォルダーには、開いただけでコマンドを実行する Git の設定が入っていることがあります。「確認しない」にすると、それも確認なしで実行されます。",
            .allowedGit: "許可したリポジトリ", .forgetAllowedGit: "すべて取り消す",
            .theme: "カラーテーマ", .language: "言語", .fontSize: "フォントサイズ",
            .indentGuides: "インデントのガイド線を表示する",
            .lineWrap: "長い行の折り返し", .lineWrapText: "文章だけ（Markdown、LaTeX、Typst、プレーンテキスト）", .lineWrapAlways: "すべてのファイル",
            .lineWrapNever: "折り返さない",
            .zoomIn: "文字を大きく", .zoomOut: "文字を小さく", .resetZoom: "文字サイズをリセット",
            .themeSystem: "システムに合わせる", .themeLight: "ライト", .themeDark: "ダーク",
            .languageHint: "一部のメニュー（ウインドウ、ヘルプ、標準の項目）は、次にアプリを開いたときに切り替わります。",
            .previews: "プレビュー", .previewScripts: "HTML プレビューのスクリプト",
            .scriptsAsk: "プレビューで許可するまで実行しない", .scriptsAlways: "常に実行する", .scriptsNever: "実行しない",
            .previewNetwork: "プレビューにネットワークからの読み込みを許可する",
            .previewNetworkHint: "オフのとき、HTML と Markdown のプレビューは開いたフォルダー内のファイルだけを読みます。",
            .mermaid: "Mermaid の図", .mermaidNone: "ファイルを選んでいません", .mermaidChoose: "ファイルを選ぶ…",
            .mermaidMissing: "ファイルを読めません。図はコードのまま表示されます。",
            .mermaidHint: "Markdown のプレビューに図を描きます。Mermaid は Tamu Code に含まれていません。mermaid.min.js を 1 度ダウンロードして、ここで選んでください。 https://cdn.jsdelivr.net/npm/mermaid/dist/mermaid.min.js",
            .saveChangesTitle: "“%@” への変更を保存しますか？",
            .saveChangesMessage: "保存しないと変更内容は失われます。",
            .save: "保存", .dontSave: "保存しない", .cancel: "キャンセル",
            .cannotEncodeTitle: "“%@” を %@ で保存できません。",
            .cannotEncodeMessage: "このエンコーディングで表せない文字が含まれています。",
            .saveAsUTF8: "UTF-8 で保存", .saveFailed: "“%@” を保存できませんでした。",
            .newFile: "新規ファイル", .newFolder: "新規フォルダー", .rename: "名前を変更", .moveToTrash: "ゴミ箱に入れる",
            .revealInFinder: "Finder で表示", .copyPath: "パスをコピー", .copyRelativePath: "相対パスをコピー",
            .movedIntoItselfTitle: "“%@” を、それ自身の中に移動することはできません。",
            .invalidNameTitle: "“%@” は名前に使えません。",
            .invalidNameMessage: "名前を空にしたり、スラッシュを含めたりすることはできません。",
            .nameTakenTitle: "“%@” という名前は、このフォルダーですでに使われています。",
            .fileOperationFailed: "“%@” の操作を完了できませんでした。",
            .openInDefaultApp: "既定のアプリで開く",
            .saveBeforeOpeningTitle: "“%@” への変更を、開く前に保存しますか？",
            .saveBeforeOpeningMessage: "ほかのアプリで開かれるのは、ディスク上の内容です。保存しない場合、変更はこのタブに残ります。",
            .saveAndOpen: "保存して開く", .openWithoutSaving: "保存せずに開く",
            .openChangedFile: "ファイルを開く",
            .changedFileMissingTitle: "“%@” を開けません。",
            .changedFileMissingMessage: "その後に移動、名前の変更、削除のいずれかをされたか、読む権限が無いか、サブモジュールのフォルダーである可能性があります。",
            .noDefaultAppTitle: "“%@” を開くアプリが設定されていません。",
            .noDefaultAppMessage: "Finder でファイルを選び、「ファイル」＞「情報を見る」の「このアプリケーションで開く」で設定できます。",
            .copyCommitHash: "コミットハッシュをコピー", .copyShortHash: "短いハッシュをコピー", .copyCommitSubject: "件名をコピー",
            .branchesWithCommit: "このコミットを含むブランチ（クリックでコピー）", .tags: "タグ",
            .switchToBranch: "“%@” に切り替える",
            .branches: "ブランチ", .remoteBranches: "リモートのブランチ",
            .unsavedBeforeSwitchTitle: "“%@” に切り替える前に、変更を保存してください。",
            .unsavedInProjectBeforeSwitchTitle: "“%1$@” に切り替える前に、プロジェクト “%2$@” の変更を保存してください。",
            .unsavedBeforeSwitchMessage: "切り替えるとディスク上のファイルが変わりますが、git はエディタの中だけにある編集を知りません。切り替えは行っていません。",
            .branchSwitchFailed: "“%@” への切り替えで、Git がエラーを返しました。",
            .branchMayBeSwitched: "すでに切り替わっている可能性があります。現在のブランチは、ウィンドウの下端で確認してください。",
            .switchRepositoryTitle: "“%1$@” 全体を “%2$@” に切り替えますか？",
            .switchRepositoryMessage: "開いているフォルダーは、このリポジトリの一部です。フォルダーの外にあるファイルも変わります。",
            .switchRepository: "切り替える",
            .branchNotSwitched: "“%@” には切り替えていません。",
            .otherRepositoryAtSwitch: "開いているフォルダーが属するリポジトリが変わりました。",
            .gitNotAllowedAtSwitch: "リポジトリの中に、先に確認が必要なものがあります。内容は「ソース管理」のパネルに出ています。",
            .saveDuringSwitchTitle: "git が “%@” への切り替えを終えていません。",
            .saveDuringSwitchMessage: "今すぐ保存すると、git が後から同じファイルを書き換えたときに、保存した内容が失われます。終わってから保存する場合、閉じようとしたタブは開いたままになります。",
            .saveNow: "今すぐ保存", .saveAfterSwitch: "終わってから保存",
            .blameUncommitted: "未コミット", .gitSettings: "Git", .changedFilesCount: "変更 %d 件",
            .lineBlame: "カーソルのある行を最後に変更した人を表示する",
            .autoFetch: "リモートから自動で fetch する",
            .autoFetchHint: "3 分ごとに行い、パスワードを尋ねることはありません。オフのとき、アプリが自分からリモートに接続することはありません。",
            .settingsFileHint: "これらの設定とショートカットは %@ に保存されます。このファイルを書き換えると、すぐに反映されます。",
            .settingsFileUnreadable: "%@ を JSON として読めません。ファイルを直すまで、ここでの変更は保存されません。",
            .icons: "アイコン", .iconRules: "個別のアイコン", .iconKindFileName: "ファイル名", .iconKindExtension: "拡張子",
            .iconKindFolder: "フォルダー名", .iconNamePlaceholder: "名前（py、Dockerfile、src）",
            .iconChooseImage: "画像を選ぶ…", .iconChooseOpenImage: "開いたときの画像…", .iconAdd: "追加",
            .iconRemove: "取り除く",
            .iconRulesHint: "画像（SVG か PNG、1 MB まで）はアプリの中にコピーされるので、選んだファイルは後から移動しても削除しても構いません。同じ名前には、個別のアイコンがアイコン一式より先に使われます。長い一致（test.ts やファイル名全体）は、短い一致（ts）より先です。",
            .iconPack: "アイコン一式", .iconPackImport: "フォルダーから読み込む…",
            .iconPackHint: "VS Code のアイコンテーマのフォルダーか、対象の名前を付けた画像のフォルダー（py.svg、folder-src.svg、folder-src-open.svg）を選びます。読み込むと、前の一式と入れ替わります。",
            .iconPackCount: "画像 %d 個",
            .iconSkipped: "%d 個の画像は読み込みませんでした（見つからない、フォルダーの外、SVG でも PNG でもない、大きすぎる）。",
            .iconInvalidName: "その名前は使えません。", .iconNotAnImage: "“%@” は SVG でも PNG でもありません。",
            .iconTooLarge: "“%@” は 1 MB を超えています。", .iconNoIcons: "そのフォルダーに画像が見つかりませんでした。",
            .iconFailed: "アイコンを保存できませんでした: %@",
            .iconUnreadableIndex: "保存済みのアイコンの一覧を読めないため、何も変更しませんでした。保存した画像は、Application Support のアプリのフォルダーに残っています。",
            .changedOnDisk: "このファイルはディスク上で変更されました。",
            .deletedOnDisk: "このファイルはディスク上で削除されました。",
            .reload: "再読み込み", .keepMine: "編集中の内容を保持",
            .conflictTitle: "“%@” は開いた後にディスク上で変更されています。",
            .conflictMessage: "上書きすると、ディスク上の内容は編集中の内容で置き換えられます。",
            .overwrite: "上書き",
            .reloadFailedTitle: "“%@” を再読み込みできません。",
            .reloadFailedMessage: "ディスク上のファイルがテキストとして読めなくなっています。編集中の内容は保持しました。",
            .binaryFile: "バイナリファイルのため表示できません。",
            .fileTooLarge: "ファイルが大きすぎるため開けません。", .unreadableFile: "このファイルは読み込めません。",
            .tableTruncated: "表の一部は表示していません（プレビューは %1$d 行、%2$d 列まで）。",
            .scriptsOff: "このプレビューではスクリプトを実行していません。",
            .scriptsOn: "このプレビューではスクリプトを実行しています。",
            .allowScripts: "スクリプトを許可", .stopScripts: "スクリプトを止める",
            .lineColumn: "%d 行、%d 列", .spaces: "スペース: %d", .tabIndent: "タブ",
            .saveWithEncoding: "エンコーディングを指定して保存", .reopenWithEncoding: "エンコーディングを指定して開き直す",
            .lineEndingMenu: "改行コード",
            .searchPlaceholder: "検索", .matchCase: "大文字と小文字を区別", .matchWholeWord: "単語単位で検索",
            .useRegex: "正規表現を使用", .noResults: "結果はありません。",
            .resultsSummary: "%d 件（%d ファイル）", .resultsTruncated: "最初の %d 件を表示しています。",
            .searching: "検索中…",
            .largeFilesSkipped: "%2$d MB を超えるファイル %1$d 個は検索していません。",
            .quickOpenPlaceholder: "ファイル名で検索（> でコマンド、: で行へ移動）",
            .goToLinePrompt: "1〜%d の行番号を入力",
            .noMatchingFiles: "一致するファイルはありません", .noMatchingCommands: "一致するコマンドはありません",
            .indexing: "ファイル一覧を作成中…",
            .quickOpenTruncated: "ファイルが多いため、先頭の %@ 件だけが対象です。",
            .shortcutFilter: "コマンドを絞り込み", .pressKeys: "キーを押してください…",
            .recordHint: "ショートカットをクリックして新しいキーを押します。Esc でキャンセル、Delete で割り当て解除。",
            .resetAll: "すべてリセット", .resetToDefault: "既定値に戻す", .conflictWith: "重複: %@",
            .notAssigned: "—",
            .welcomeQuickOpen: "ファイルに移動", .welcomeCommandPalette: "すべてのコマンドを表示",
            .welcomeOpenFolder: "フォルダーを開く",
            .menuSelection: "選択", .menuGo: "移動", .menuFile: "ファイル", .menuEdit: "編集", .menuView: "表示",
        ],
    ]

    package static let commandTitles: [AppLanguage: [CommandID: String]] = [
        .en: [
            .openFolder: "Open Folder…", .quickOpen: "Go to File…", .save: "Save", .saveAll: "Save All",
            .closeProject: "Close Project", .nextProject: "Next Project", .previousProject: "Previous Project",
            .closeTab: "Close Tab", .closeAllTabs: "Close All Tabs", .reopenClosedTab: "Reopen Closed Tab",
            .find: "Find…", .replace: "Find and Replace…", .findNext: "Find Next", .findPrevious: "Find Previous",
            .useSelectionForFind: "Use Selection for Find",
            .selectLine: "Select Line", .moveLineUp: "Move Line Up", .moveLineDown: "Move Line Down",
            .duplicateLine: "Duplicate Line", .deleteLine: "Delete Line",
            .insertLineBelow: "Insert Line Below", .insertLineAbove: "Insert Line Above",
            .indentLines: "Indent Line", .outdentLines: "Outdent Line", .toggleComment: "Toggle Line Comment",
            .goToLine: "Go to Line…", .jumpToBracket: "Go to Bracket", .nextTab: "Next Tab",
            .previousTab: "Previous Tab", .commandPalette: "Command Palette…",
            .toggleSidebar: "Toggle Sidebar", .showExplorer: "Show Explorer", .showSearch: "Search in Files",
            .showSourceControl: "Show Source Control", .showCommitGraph: "Show Commit Graph",
            .refreshGit: "Refresh Git Information",
            .togglePreview: "Toggle Preview", .toggleSplitPreview: "Toggle Preview to the Side",
            .togglePreviewScripts: "Allow or Stop Scripts in Preview",
            .toggleLineWrap: "Toggle Line Wrap in This Tab",
            .fold: "Fold", .unfold: "Unfold", .foldAll: "Fold All", .unfoldAll: "Unfold All",
            .zoomIn: "Increase Font Size", .zoomOut: "Decrease Font Size", .resetZoom: "Reset Font Size",
        ],
        .ja: [
            .openFolder: "フォルダーを開く…", .quickOpen: "ファイルに移動…", .save: "保存", .saveAll: "すべて保存",
            .closeProject: "プロジェクトを閉じる", .nextProject: "次のプロジェクト", .previousProject: "前のプロジェクト",
            .closeTab: "タブを閉じる", .closeAllTabs: "すべてのタブを閉じる", .reopenClosedTab: "閉じたタブを開き直す",
            .find: "検索…", .replace: "検索と置換…", .findNext: "次を検索", .findPrevious: "前を検索",
            .useSelectionForFind: "選択範囲を検索に使用",
            .selectLine: "行を選択", .moveLineUp: "行を上へ移動", .moveLineDown: "行を下へ移動",
            .duplicateLine: "行を複製", .deleteLine: "行を削除",
            .insertLineBelow: "下に行を挿入", .insertLineAbove: "上に行を挿入",
            .indentLines: "インデント", .outdentLines: "インデント解除", .toggleComment: "行コメントの切り替え",
            .goToLine: "行へ移動…", .jumpToBracket: "対応する括弧へ移動", .nextTab: "次のタブ",
            .previousTab: "前のタブ", .commandPalette: "コマンドパレット…",
            .toggleSidebar: "サイドバーの表示切り替え", .showExplorer: "エクスプローラーを表示",
            .showSearch: "ファイル全体を検索", .showSourceControl: "ソース管理を表示",
            .showCommitGraph: "コミットグラフを表示", .refreshGit: "Git の情報を更新",
            .togglePreview: "プレビューの切り替え", .toggleSplitPreview: "プレビューを横に並べる／戻す",
            .togglePreviewScripts: "プレビューのスクリプトを許可／停止",
            .toggleLineWrap: "このタブの行の折り返しの切り替え",
            .fold: "折りたたむ", .unfold: "展開", .foldAll: "すべて折りたたむ", .unfoldAll: "すべて展開",
            .zoomIn: "文字を大きく", .zoomOut: "文字を小さく", .resetZoom: "文字サイズをリセット",
        ],
    ]

    package static func string(_ key: L10nKey, _ lang: AppLanguage) -> String {
        tables[lang]?[key] ?? tables[.en]?[key] ?? key.rawValue
    }

    package static func title(_ id: CommandID, _ lang: AppLanguage) -> String {
        commandTitles[lang]?[id] ?? commandTitles[.en]?[id] ?? id.rawValue
    }
}
