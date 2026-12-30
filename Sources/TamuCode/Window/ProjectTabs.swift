import AppKit
import SwiftUI
import TamuCore

/// The projects of the window as tabs in the title bar, and the button that opens another folder.
///
/// Several projects lie in one groove, which they fill in equal parts, and the one that is shown stands out of it.
/// One project alone has nothing to be told apart from: there is only its name, and the window is moved by it like
/// by any title.
struct ProjectTabs: View {
    let projects: Projects
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.theme) private var theme
    @Namespace private var mark
    /// How wide all tabs are together; nil until they were measured
    @State private var width: CGFloat?
    /// The tab that is dragged out of the window
    @State private var torn = TornTab()
    /// The window is moved by its only project, maybe onto another one
    @State private var join = WindowJoin()

    var body: some View {
        let tabs = projects.tabs, workspace = projects.workspace
        HStack(spacing: Theme.Metrics.titleBarSpacing) {
            // The tabs take the click that brings their window to the front, too: a drag that begins with it would be
            // the system's, and move the window
            if tabs.count > 1 {
                groove(tabs).allowsWindowActivationEvents()
            } else {
                HStack {
                    if let project = tabs.first {
                        ProjectItem(project: project, projects: projects)
                            .gesture(WindowDragGesture().onChanged { _ in join.begin(project, in: projects) })
                    }
                }
                // Takes the clicks in the same place as the groove, and moves the window itself. The system is not
                // always told when that place changes: after all but one project were closed, it was still the groove's.
                // Beside the name it is only moved: taken there, it does not go into another one.
                .frame(maxWidth: .infinity, minHeight: Theme.Metrics.titleBarItemHeight)
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
                .allowsWindowActivationEvents()
            }
            TitleBarButton(command: .openFolder, icon: "plus", workspace: workspace)
        }
    }

    private func groove(_ tabs: [Project]) -> some View {
        // Projects of the same name also show the folder they are in
        let sameName = Dictionary(tabs.map { (projects.name(of: $0), 1) }, uniquingKeysWith: +)
        return GeometryReader { place in
            let each = Self.tabWidth(of: tabs.count, in: place.size.width)
            ScrollViewReader { proxy in
                let reveal = { withAnimation(reduceMotion ? nil : Theme.Motion.tab) { proxy.scrollTo(projects.front.id) } }
                ScrollView(.horizontal, showsIndicators: false) {
                    TabRow(items: { projects.tabs }, shown: projects.front.id, padding: Theme.Metrics.projectTabInset,
                           show: { projects.show($0) }, move: { projects.move($0, toPlaceOf: $1) },
                           moved: reveal, tear: tear(each)) { project, lifted in
                        ProjectItem(project: project, projects: projects, width: each,
                                    parent: sameName[projects.name(of: project), default: 0] > 1 ? parent(of: project) : nil,
                                    divided: isDivided(project, in: tabs), lifted: lifted, mark: lifted ? nil : mark)
                    } trailing: {}
                        .frame(height: Theme.Metrics.titleBarItemHeight)
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .onChange(of: projects.front.id) { reveal() }
                // A tab that has just come has no place to scroll to before the row was measured with it. At
                // launch all of them have just come.
                .onChange(of: width) { proxy.scrollTo(projects.front.id) }
                // The groove got narrower, but the tabs did not (as in `TabBar`)
                .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.width } action: { _, _ in
                    proxy.scrollTo(projects.front.id)
                }
            }
        }
        .frame(height: Theme.Metrics.titleBarItemHeight)
        .titleBarItem(theme)
    }

    /// A project that is dragged out of the groove goes to the window it is let go of over, or gets one of its own
    private func tear(_ width: CGFloat) -> TabTear<Project> {
        TabTear(held: { project, y in
            torn.follow(isOutside: y < -Theme.Metrics.tearDistance || y > Theme.Metrics.titleBarItemHeight + Theme.Metrics.tearDistance) {
                ProjectItem(project: project, projects: projects, width: min(width, Theme.Metrics.projectTornWidth), lifted: true)
            }
        }, dropped: { project in
            torn.end()
            projects.windows?.drop(project, at: torn.pointer)
        }, givenUp: { torn.end() })
    }

    /// An equal part of the groove for each, until that gets too narrow
    static func tabWidth(of count: Int, in width: CGFloat) -> CGFloat {
        let count = CGFloat(max(count, 1))
        let room = width - 2 * Theme.Metrics.projectTabInset - (count - 1) * Theme.Metrics.tabSpacing
        return max(room / count, Theme.Metrics.projectTabMinimum)
    }

    /// A line parts a tab from the one before it, unless one of the two stands out by itself
    private func isDivided(_ project: Project, in tabs: [Project]) -> Bool {
        guard let place = tabs.firstIndex(where: { $0 === project }), place > 0 else { return false }
        return tabs[place] !== projects.front && tabs[place - 1] !== projects.front
    }

    private func parent(of project: Project) -> String? {
        project.folder?.deletingLastPathComponent().lastPathComponent
    }
}

/// A project's tab: the name in the middle, at the left the button that closes it, at the right the key that leads
/// here
private struct ProjectItem: View {
    let project: Project
    let projects: Projects
    /// nil for a project that is the only one
    var width: CGFloat?
    var parent: String?
    /// A line before it
    var divided = false
    var lifted = false
    var mark: Namespace.ID?
    @State private var hovered = false
    @Environment(\.theme) private var theme

    var body: some View {
        let shown = projects.front === project, dirty = project.hasUnsavedEdits
        let language = projects.workspace.language, key = key
        // The number is right only while the projects behind are kept up to date
        let changes = projects.workspace.settings.backgroundProjects ? project.workspace?.git.changes.count ?? 0 : 0
        let name = HStack(spacing: 5) {
            Text(projects.name(of: project)).lineLimit(1).truncationMode(.middle).fontWeight(shown ? .medium : .regular)
                .foregroundStyle(shown ? theme.text : theme.textMuted)
            if let parent {
                Text(parent).lineLimit(1).font(Theme.Fonts.caption).foregroundStyle(theme.textMuted)
            }
            if changes > 0 { CountBadge(count: changes) }
        }
        let right: CGFloat = key == nil ? 24 : 42
        // In the middle of the tab, whatever is beside it; a name that is too long for that gets all the room
        ViewThatFits(in: .horizontal) {
            name.padding(.horizontal, right)
            name.padding(.leading, 24).padding(.trailing, right)
        }
        .frame(width: width, height: Theme.Metrics.projectTabHeight)
        .overlay(alignment: .leading) {
            TabCloseButton(dirty: dirty, tabHovered: hovered, visible: hovered || dirty) { projects.close(project) }
                // Unlike the rest of the tab, it does nothing on the click that brings the window to the front
                .allowsWindowActivationEvents(false)
                .padding(.leading, 5)
                .help(projects.workspace.tooltip(.closeProject))
        }
        .overlay(alignment: .trailing) {
            if let key {
                Text(key.display).font(Theme.Fonts.caption).foregroundStyle(theme.textMuted).padding(.trailing, 10)
            }
        }
        .font(Theme.Fonts.small)
        .background { if width != nil { plate(shown) } }
        .overlay(alignment: .leading) {
            Rectangle().fill(theme.border).frame(width: 1, height: 12).offset(x: -1.5).opacity(divided ? 1 : 0)
        }
        .contentShape(Capsule())
        .animation(Theme.Motion.hover, value: hovered)
        .onTapGesture { projects.show(project) }
        .onHover { hovered = $0 }
        .contextMenu {
            Button(L10n.title(.closeProject, language)) { projects.close(project) }
            if let windows = projects.windows, windows.list.count > 1 || projects.tabs.count > 1 {
                Divider()
                if projects.tabs.count > 1 {
                    Button(L10n.string(.moveToNewWindow, language)) { windows.move(project, to: nil) }
                }
                // What a drag onto the other window's title bar does, too
                ForEach(windows.list.filter { $0 !== projects }) { other in
                    Button(String(format: L10n.string(.moveToWindow, language), other.name(of: other.front))) {
                        windows.move(project, to: other)
                    }
                }
            }
            if let folder = project.folder {
                Divider()
                Button(L10n.string(.revealInFinder, language)) { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                Button(L10n.string(.copyPath, language)) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(folder.path, forType: .string)
                }
            }
        }
        .help(help(changes, language))
    }

    /// The mark of the shown project, which travels from tab to tab, or a lighter one under the pointer
    @ViewBuilder
    private func plate(_ shown: Bool) -> some View {
        if shown {
            let plate = Capsule().fill(theme.projectPlate)
                .overlay(Capsule().strokeBorder(theme.projectPlateEdge, lineWidth: 0.75))
                .shadow(color: .black.opacity(lifted ? 0.3 : 0.12), radius: lifted ? 5 : 1, y: lifted ? 1.5 : 0.5)
            if let mark { plate.matchedGeometryEffect(id: "shown", in: mark) } else { plate }
        } else if hovered {
            Capsule().fill(theme.tabHover)
        }
    }

    /// nil when there is no room for it, too
    private var key: KeyBinding? {
        guard let width, width >= Theme.Metrics.projectKeyMinimum,
              let place = projects.tabs.firstIndex(where: { $0 === project }) else { return nil }
        return projects.workspace.keyBindings.tabKey(.project(place))
    }

    private func help(_ changes: Int, _ language: AppLanguage) -> String {
        let place = project.folder?.path ?? L10n.string(.noFolder, language)
        return changes > 0 ? place + " — " + String(format: L10n.string(.changedFilesCount, language), changes) : place
    }
}

/// A round button of the title bar, for a command
struct TitleBarButton: View {
    let command: CommandID
    let icon: String
    let workspace: Workspace
    @State private var hovered = false
    @Environment(\.theme) private var theme

    var body: some View {
        Button { workspace.perform(command) } label: {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .frame(width: Theme.Metrics.titleBarItemHeight, height: Theme.Metrics.titleBarItemHeight)
                .background(hovered ? theme.tabHover : .clear)
                .titleBarItem(theme)
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.textMuted)
        .onHover { hovered = $0 }
        .help(workspace.tooltip(command))
        .accessibilityLabel(L10n.title(command, workspace.language))
    }
}

/// Draws a project's tab at the pointer while it is dragged out of its window: nothing the window draws can be seen
/// beyond its edges
@MainActor
private final class TornTab {
    private var panel: NSPanel?
    /// Where the pointer is on the screen
    private(set) var pointer = CGPoint.zero

    /// The pointer has moved. `isOutside`: above or below the row. Past the sides of the window the tab is out of it
    /// as well. Returns whether it is.
    func follow(isOutside: Bool, _ tab: () -> some View) -> Bool {
        // The window the drag began in gets all of its events
        guard let event = NSApp.currentEvent, let window = event.window else { return panel != nil }
        pointer = window.convertPoint(toScreen: event.locationInWindow)
        guard isOutside || pointer.x < window.frame.minX || pointer.x > window.frame.maxX else {
            end()
            return false
        }
        let panel = panel ?? make(tab().padding(8), like: window)
        self.panel = panel
        panel.setFrameOrigin(NSPoint(x: pointer.x - panel.frame.width / 2, y: pointer.y - panel.frame.height / 2))
        panel.orderFront(nil)
        return true
    }

    func end() {
        panel?.orderOut(nil)
        panel = nil
    }

    private func make(_ content: some View, like window: NSWindow) -> NSPanel {
        let host = NSHostingView(rootView: content)
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.appearance = window.effectiveAppearance
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // the tab has its own
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = host
        return panel
    }
}
