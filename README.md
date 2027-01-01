# Tamu Code

[日本語](README.ja.md)

A lightweight code editor and file viewer for macOS, written in Swift with no third-party dependencies. It edits code, shows HTML, Markdown, CSV, PDF, Office documents, images and 3D models, and draws the Git history as a commit graph.

![The window of Tamu Code: two projects as tabs, the commit graph in the sidebar, and a Swift file in the editor](docs/images/window.png)

> **Status: early version (0.1.0), source only.** There is no app to download: [build it](#build-run-and-test) with Xcode. The colors and sizes of the window are provisional. The logic has unit tests, and the window has been tried by hand, except for two things that have only been checked with events sent to the app: dragging projects between windows, and the window's buttons in full screen.

## Features

### Editor

- Syntax highlighting ([languages](#supported-files)), automatic indentation, line editing commands, bracket matching, and thin guides down the levels of indentation.
- Line numbers, and markers for the lines that differ from the Git index.
- Long lines are wrapped in Markdown, LaTeX, Typst and plain text, and go on to the right in code. A setting changes that, and ⌥Z switches it for one tab. The later rows of a wrapped line begin at its indentation.
- Folding of blocks of code (by indentation, in any language) and of the sections of a Markdown file: with the arrow that shows next to the line number under the pointer, or with Fold ⌥⌘[ and Unfold ⌥⌘]. An edit that would remove or replace folded lines only opens them the first time, so that nothing goes away unseen.
- Files are saved through a temporary file. When another app has changed the file in the meantime, saving asks before it overwrites the change.

### Previews and viewers

- HTML and Markdown are shown as a page, CSV as a table and SVG as an image, instead of the editor (Toggle Preview ⇧⌘V) or next to it (Toggle Preview to the Side ⌥⌘V). An SVG has its image next to it from the start. A preview shows the text as it is in the editor, saved or not, and follows it when typing pauses.
- Images, PDF, XLSX and DOCX are view only. When another app saves the file, the viewer shows the new content; a PDF stays at its page, an XLSX or DOCX starts at the top again.
- 3D models: turn the model with a drag (one finger on a touch screen, or the mouse or trackpad), move it with two fingers, zoom with a pinch or the mouse wheel, and double-click or double-tap to come back to the first view. A model does not follow changes on disk: open the tab again.
- Mermaid diagrams in Markdown previews, drawn with [your own copy of Mermaid](#mermaid-diagrams).

### Projects and windows

- Every folder you open is a project, with a tab in the title bar. Going from one to another (a click, ⌥⌘← and ⌥⌘→, or ⌥⌘1 to ⌥⌘9 and ⌥⌘0 for the first ten) keeps the files, the unsaved changes and the sidebar of each.
- A project can have a window of its own: drag its tab out of the row, or use the menu of a secondary click on the tab. Dropping the tab on the title bar of another window moves the project there, with its files and unsaved changes. A window with one project is moved by the project's name, and dropping it on the title bar of another window joins the two.
- All projects and windows come back on the next launch. Only the project in front is read then, and the others when you go to them. A project that is not in front follows neither the disk nor Git until you come back to it, unless a setting says so.
- The tabs of the files can be reordered by dragging; ⌘1 to ⌘9 and ⌘0 go to the first ten.

### Files, search and commands

- A file tree with icons by file type: the logo of the language or tool where its owner allows that, and otherwise letters or a symbol in its color. Tests have a flask in the color of their language, told by the names the common test tools go by (`App.test.tsx`, `UserTest.php`, `test_main.py`). What Git ignores is dimmed, and what is not committed has a color of its own and a letter at the end of the row: `M` modified, `A` added, `U` untracked, `!` in conflict. A dot marks a folder with changes in it.
- New file, new folder, rename and move to the Trash on a secondary click, and moving by dragging an entry onto a folder. Nothing that exists is replaced, nothing is deleted for good, and the tabs of a renamed or moved file follow it. The same menu copies the path and opens the file in its default app.
- Quick Open ⌘P, the command palette ⇧⌘P, Go to Line ⌃G, and project-wide search ⇧⌘F.
- The sidebar is shown and hidden by the button at the left of the title bar, by ⌘B, or by moving two fingers sideways on the trackpad where nothing under the pointer scrolls that way.

### Git

- The commit graph, the uncommitted changes, and the diff of a changed file in either of them (read-only). “Open File” leads from the diff to the file, at the first line that changed; in the lists, the button that a row shows under the pointer opens the file. Of a submodule only a change of its commit is listed, not what is uncommitted inside it: open its folder to see that.
- The branch in the status bar, which also switches to another one. While there are unsaved edits, it does not switch.
- At the end of the line the cursor is on: who last changed it, when, and with what commit.
- Fetching from the remote every few minutes, when turned on.
- Switching branches and fetching are the only two things that change a repository. Tamu Code does not commit, push, stash or discard.
- The settings of a repository can name commands that Git runs. A folder from somebody else, with its `.git` in it, would run them as soon as it is opened. So Git stays off in a repository that has more than the everyday settings, a hook, or a link in its `.git`, until you allow it in the panel of the changes. Until then Git is only asked where the repository is and which settings it has, which runs none of them. What you allow is the repository, with whatever its settings become later; the settings window takes it back. Files can be viewed and edited either way. [A setting](#settings-file) asks in every repository, or in none.

### Settings and the rest of the system

- Light or dark, English or Japanese, the font size, and keyboard shortcuts that are changed by recording a key. All settings are in [a JSON file](#settings-file) that can be changed from outside the app as well.
- Your own icons for a file name, an extension or a folder name (SVG or PNG), or a whole set read from a folder: an icon theme of VS Code, or images named after what they stand for (`py.svg`, `folder-src.svg`, `folder-src-open.svg`). They are copied into the app's folder in Application Support, and come before the app's own.
- Two items in the Finder menu for folders (under Quick Actions or Services): "Open in TamuCode" and "Open in New TamuCode Window". They need the app bundle: `swift run` does not add them.

## Supported files

The file name's extension decides how a file is shown.

| Files | Extensions | Shown as |
| --- | --- | --- |
| HTML | `html`, `htm` | text in the editor, with a preview as a page |
| Markdown | `md`, `markdown` | text in the editor, with a preview as a page |
| CSV | `csv` | text in the editor, with a preview as a table (up to 20,000 rows and 200 columns) |
| SVG | `svg` | text in the editor, with its image next to it |
| Images | `png`, `jpg`, `jpeg`, `gif`, `webp`, `heic` | an image (view only, up to 268 million pixels; an animated `png` with more in all its frames does not move) |
| PDF | `pdf` | pages (view only) |
| Office documents | `xlsx`, `docx` | the system's Quick Look preview (view only) |
| 3D models | `usdz`, `usd`, `usda`, `usdc`, `obj`, `stl`, `ply`, `abc` | a model to turn, move and zoom (view only, up to 64 MB). glTF is not supported. |
| Any other text | | text in the editor |

- Text files open up to 20 MB, in UTF-8, UTF-16 (with a byte order mark), Shift_JIS, EUC-JP, ISO-2022-JP or Latin-1.
- Syntax highlighting:
  - Swift, Objective-C, C, C++, C#, F#, Visual Basic, Go, Rust, Zig, D, Java, Kotlin, Scala, Groovy (Gradle), Dart, Python, PHP, Ruby, Crystal, Perl, Raku, Lua, R, Julia, MATLAB, Elixir, Gleam, Erlang, Haskell, PureScript, Elm, OCaml, Clojure, Lisp, Scheme, Nim, Pascal, Ada, Fortran, COBOL, Haxe, GDScript, Solidity, Assembly, Verilog, VHDL and the shader languages
  - JavaScript and TypeScript, with JSX and TSX; HTML, XML, CSS, SCSS, Less, Stylus; Vue, Svelte and Astro; the templates of Blade, ERB, EJS, JSP, Razor, EEx, Twig, Jinja, Liquid, Handlebars, Pug and Haml. Code in a page (PHP, a script, a style, an expression in braces) is read in its own language.
  - Shell, PowerShell, Batch, Awk, Tcl, Vim Script, AppleScript; SQL, GraphQL, Protocol Buffers, Prisma; Markdown, LaTeX, Typst; Gherkin and diffs
  - JSON, YAML, TOML, INI, `.env`, nginx, Apache, Caddy, HAProxy, Terraform, Bicep, Nix, Dockerfile, Makefile, CMake, Bazel. The configuration of nginx and Apache is told by its name or by its folder (`nginx/conf.d/default.conf`).

## What a preview may do

HTML and Markdown previews are static by default: no script runs, nothing is fetched from the network, and only files in the opened folder are read (for a file opened without a folder: the folder it is in). Scripts can be allowed for one HTML preview with its button. Two settings can allow scripts always or never, and open the network.

Known limit: with scripts allowed and the network closed, a script can still make WebKit open a connection to a host of its choosing by clicking a link. No request is sent on it, but the name of the host can carry a few words. WebRTC and WebTransport are off in every preview, also with the network open.

### Mermaid diagrams

Tamu Code does not come with Mermaid. Download `mermaid.min.js` once (versions 10, 11 and 13 were tried) and choose it in the settings. Without it, or when a diagram has a mistake in it, the code is shown.

Mermaid runs apart from the preview, where requests to the network are blocked and there is no way to read your files. The preview gets the finished image and still runs no script. It is still a script that you choose, with the known limit above: take it from a source you trust.

## Weight

Staying light comes before features. These are the goals, for one project with no viewer open, and what was measured last (December 2026, the executable in January 2027; a MacBook Pro with an M5 Pro, medians, with the app in front). Three of the five are missed at the moment.

| | Goal | Measured |
| --- | --- | --- |
| Launch with nothing to open | 275 ms | 260 ms |
| Launch with a folder | 275 ms | 281 ms (missed) |
| Memory with a folder open | 36 MB | 36.6 MB (missed) |
| Memory with a file shown in the editor | 60 MB | 62.2 MB (missed) |
| Executable | 3.2 MB | 3.20 MB |

## Requirements

- macOS 27 or later
- Xcode 27 or later. The package is built and tested with Xcode's toolchain; the Command Line Tools alone are not supported.
- For the Git features, git 2.45.1 or later: the one that comes with Xcode or the Command Line Tools, or one from Homebrew. An older one is not used. Tamu Code does not come with its own.

## Build, run and test

If `xcode-select -p` points at the Command Line Tools, `swift build` fails. Point the `swift` commands at Xcode first; there is no need to change the system setting.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
```

To build the app:

```sh
git clone https://github.com/tamu-projects/tamu-code.git
cd tamu-code
scripts/bundle.sh
open dist/TamuCode.app
```

The script builds a release of the app in `dist/` and finds Xcode by itself.

To work on it:

```sh
swift build
swift run TamuCode
swift test
```

`swift run TamuCode` can be given folders and files, as in `swift run TamuCode . README.md`: they come to the front, next to the projects of the last session.

## Settings file

The settings are kept in a JSON file, so that they can be changed from outside the app as well: by hand, by a script, or by a coding agent such as Claude Code. The app reads the file again whenever it changes, and what the settings window changes is written to the same file.

```
~/Library/Application Support/org.tamucode.TamuCode/settings.json
```

| Key | Values | Default |
| --- | --- | --- |
| `appearance` | `"system"`, `"light"`, `"dark"` | `"system"` |
| `language` | `"en"`, `"ja"` | the system's language |
| `editorFontSize` | a number from 8 to 40 | 13 |
| `indentGuides` | `true`, `false` (the thin lines down the levels of indentation in the editor) | `true` |
| `lineWrap` | `"text"` (long lines are wrapped in Markdown, LaTeX, Typst and files of no known language, but not in CSV), `"always"`, `"never"` | `"text"` |
| `lineBlame` | `true`, `false` (after the line the cursor is on: who last changed it, when, and the commit's summary) | `true` |
| `autoFetch` | `true`, `false` (fetch from the remote of the open repository every 3 minutes: it brings the remote's branches up to date, and new tags with them, deletes nothing whatever git is set to prune, and never asks for a password; it does not run when the remote is set up to fetch into the repository's own branches or tags) | `false` |
| `askBeforeGit` | `"unusual"` (Git stays off until you allow it in a repository that has settings, hooks or links of its own that could run commands or change files outside it), `"always"` (in every repository, until you allow it there), `"never"` (Git runs everywhere, with whatever a repository says: open only folders you trust) | `"unusual"` |
| `backgroundProjects` | `true`, `false` (the projects that are not in front go on following the disk and Git, and the tabs of the projects carry the number of changed files; `false`: a project catches up when you come back to it) | `false` |
| `previewScripts` | `"ask"` (off until allowed for one preview), `"always"`, `"never"` | `"ask"` |
| `previewAllowsNetwork` | `true`, `false` | `false` |
| `mermaidScript` | the full path of `mermaid.min.js`, which draws the Mermaid diagrams of Markdown previews (`~` stands for the home folder); `""`: diagrams are shown as code | `""` |
| `keyBindings` | an object from a command's name to its shortcut, such as `{"save": "ctrl+cmd+s", "quickOpen": null}`; `null` leaves the command without a shortcut | `{}` |

- A shortcut is the modifiers and the key joined by `+`: `cmd`, `shift`, `opt`, `ctrl`, then a character or one of `up`, `down`, `left`, `right`, `return`, `tab`, `delete`, `forwardDelete`, `escape`, `space`, `home`, `end`, `pageUp`, `pageDown`, `f1` to `f12`. The names of the commands are the cases of `CommandID` in `Sources/TamuCore/Commands/CommandID.swift`. The number keys that go to a tab (⌘1, ⌥⌘1 and so on) are no commands and cannot be moved to other keys; a command that is given one of them takes its place.
- A key that is missing, or whose value is not one of those above, counts as the default, except that a font size below 8 or above 40 counts as 8 or 40. Keys the app does not know are kept when it writes the file.
- While the file is not valid JSON the app keeps the settings it has and does not write the file; it says so in the settings window.

## Source layout

- `Sources/TamuCore`: the core, which uses neither AppKit nor SwiftUI (documents, Git, search, syntax highlighting, the contents of the previews).
- `Sources/TamuCode`: the app (SwiftUI and AppKit).
- `Tests/TamuCodeTests`: unit tests written with Swift Testing.
- `design/`: the app's icon, and the logos of languages and tools. `scripts/make-logos.sh` packs the logos into the source.
- `docs/`: design notes in Japanese. `hardening-scope.md` lists the safety rules that are kept and those that were left out, and `measurements.md` holds the launch, memory and search timings.
- `CLAUDE.md` and `.claude/rules/`: instructions for coding agents, in Japanese. `.refactor-sweep/` holds the settings of a tool of the author's that cleans up the code.

## Security

[SECURITY.md](SECURITY.md) says how to report a security problem without making it public.

## License

[MIT](LICENSE), except for the logos of languages and tools in `design/logos` (and packed in `Sources/TamuCode/Window/LogoData.swift`), which belong to their owners. [Their list](design/logos/README.md) has the source and the terms of each.

## Credits

- The Git logo that marks git's files (`.gitignore` and the like) is redrawn from the [Git Logo](https://git-scm.com/community/logos) by Jason Long, licensed under the [Creative Commons Attribution 3.0 Unported License](https://creativecommons.org/licenses/by/3.0/).
- The logos of languages and tools mark the files that belong to them, and nothing else. They are trademarks of their owners. [design/logos](design/logos/README.md) lists where each comes from, who made it and on what terms, with the notices they ask for; the app has the list with it as well. "Python" and the Python logos are trademarks of the Python Software Foundation.
- The other built-in icons are symbols of the system (SF Symbols), letters, and shapes drawn by the app. Swift files carry the system's own symbol for Swift. Where the owner of a logo asks for permission first (React, Vue, Docker, nginx, Microsoft for TypeScript and C#, and others), the files have a letter or a generic symbol in its color, and so have the files written for coding assistants (`CLAUDE.md`, `AGENTS.md`, `GEMINI.md` and the like).
- Tamu Code is not affiliated with any of these projects or companies.
