import Foundation

/// The setting for scripts in HTML previews
package enum PreviewScripts: String, Sendable, CaseIterable {
    /// Off, until the user allows them for one preview with its button (the default)
    case ask
    /// On in every preview
    case always
    /// Off, and there is no button to turn them on
    case never
}

/// What one web preview may do. It is put together from the settings and from what the user allowed for this
/// preview, and it is the only place where those turn into decisions.
///
/// By default a preview is static: no script runs and nothing is fetched from the network. What it may read
/// from disk does not depend on this at all (see `PreviewAddress`): that stays inside the opened folder.
package struct WebPreviewPolicy: Sendable, Equatable {
    /// Scripts in the page run
    package let scripts: Bool
    /// The page may load from the network (http, https, WebSocket)
    package let network: Bool

    package init(scripts: Bool, network: Bool) {
        self.scripts = scripts
        self.network = network
    }

    /// - Parameters:
    ///   - kind: Markdown never runs scripts: its preview is made by the app and contains none
    ///   - allowedForThisPreview: the user pressed the preview's button; counts only with the `ask` setting
    package init(kind: ViewerKind, scripts setting: PreviewScripts, allowedForThisPreview: Bool, network: Bool) {
        let scripts: Bool = switch setting {
        case .ask: allowedForThisPreview
        case .always: true
        case .never: false
        }
        self.init(scripts: kind == .html && scripts, network: network)
    }

    package static func offersScriptButton(kind: ViewerKind, scripts setting: PreviewScripts) -> Bool {
        kind == .html && setting == .ask
    }

    package enum Navigation: Equatable, Sendable {
        case allow
        case cancel
        /// Not followed in the preview; handed to the user's browser instead
        case openInBrowser
    }

    /// What to do when the page wants to go somewhere. The preview itself never leaves its document.
    /// - Parameters:
    ///   - document: the address of the previewed document (`PreviewAddress.documentURL`)
    ///   - isLinkClick: the navigation came from a link being activated
    package func navigation(to url: URL, document: URL, isMainFrame: Bool, isLinkClick: Bool) -> Navigation {
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == PreviewAddress.scheme {
            // A frame inside the page may show another file (the app still decides whether it is read).
            // The page itself only moves within itself (a link to a heading).
            return !isMainFrame || PreviewAddress.isSamePage(url, document) ? .allow : .cancel
        }
        let isWeb = scheme == "http" || scheme == "https"
        if !isMainFrame {
            if scheme == "about" || scheme == "data" || scheme == "blob" { return .allow }
            return isWeb && network ? .allow : .cancel
        }
        // A click on a link to the web opens the browser. Not while scripts run with the network closed: a
        // script can click links too, and the address it clicks could carry what it has read.
        if isLinkClick, isWeb || scheme == "mailto", !scripts || network { return .openInBrowser }
        return .cancel
    }

    /// The content rules that keep a page off the network (WebKit's content blocker format). Attached to the
    /// preview unless `network` is allowed.
    package static let networkBlockingRules = """
        [{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},\
        {"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}}]
        """
}
