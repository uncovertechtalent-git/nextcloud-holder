import Foundation

/// How a navigation started.
public enum NavigationKind: Sendable {
    /// The user clicked a link.
    case linkClick
    /// Page script started a new top-level navigation from a settled page (no load in flight), for
    /// example a menu that sets `location`. Re-routed to another app's panel, never to the browser.
    case script
    /// Anything else: redirects inside a load, form posts, reloads, back and forward. Never re-routed,
    /// so login flows through the identity provider are never broken.
    case other
}

public enum RouteDecision: Equatable, Sendable {
    /// Let the panel load the URL itself.
    case allow
    /// Hand the URL to the system default browser (or mail client) and cancel it in the holder.
    case openExternally
    /// Cancel here and show the panel of another configured app. `load` is nil when the link points
    /// at the app's root, so the kept-alive panel is shown as it is; otherwise the panel loads the deep link.
    case switchToApp(id: String, load: URL?)
}

public struct Router: Sendable {
    public let config: HolderConfig

    public init(config: HolderConfig) { self.config = config }

    /// The URL a panel opens first: `<server>/apps/<id>/`.
    /// Built from components: `URL.appending(path:)` doubles the trailing slash on macOS 15's Foundation.
    public func appURL(_ id: String) -> URL {
        let base = config.server.path.split(separator: "/").joined(separator: "/")
        var parts = URLComponents()
        parts.scheme = config.server.scheme
        parts.host = config.server.host
        parts.port = config.server.port
        parts.path = "/" + (base.isEmpty ? "" : base + "/") + "apps/\(id)/"
        return parts.url ?? config.server
    }

    /// True when a web origin (host and port, as WebKit reports it) is the configured server.
    public func isServerOrigin(host: String, port: Int) -> Bool {
        guard host.lowercased() == config.server.host?.lowercased() else { return false }
        // WebKit reports 0 for a scheme's default port.
        let schemeDefault = config.server.scheme?.lowercased() == "http" ? 80 : 443
        let effective = port == 0 ? schemeDefault : port
        return effective == effectivePort(config.server)
    }

    /// True for the server's own login page (`/login` or `/index.php/login` under the base path).
    public func isLoginPage(_ url: URL) -> Bool {
        isServer(url) && relativeComponents(url) == ["login"]
    }

    func isServer(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), let serverHost = config.server.host?.lowercased() else { return false }
        return host == serverHost && effectivePort(url) == effectivePort(config.server)
    }

    private func effectivePort(_ url: URL) -> Int? {
        if let port = url.port { return port }
        switch url.scheme?.lowercased() {
        case "https": return 443
        case "http": return 80
        default: return nil
        }
    }

    /// Path components after the server's base path, with a leading `index.php` dropped.
    private func relativeComponents(_ url: URL) -> [String]? {
        let base = config.server.path.split(separator: "/").map(String.init)
        var parts = url.path.split(separator: "/").map(String.init)
        guard parts.starts(with: base) else { return nil }
        parts.removeFirst(base.count)
        if parts.first == "index.php" { parts.removeFirst() }
        return parts
    }

    /// The Nextcloud app id a server URL belongs to, if it has the shape `/apps/<id>/...`.
    public func appID(of url: URL) -> String? {
        guard isServer(url), let parts = relativeComponents(url), parts.count >= 2, parts[0] == "apps" else {
            return nil
        }
        return parts[1]
    }

    private func isAppRoot(_ url: URL) -> Bool {
        guard let parts = relativeComponents(url) else { return false }
        return parts.count == 2 && (url.query ?? "").isEmpty && (url.fragment ?? "").isEmpty
    }

    public func decide(
        url: URL, kind: NavigationKind, currentApp: String, currentPageHost: String?
    ) -> RouteDecision {
        let scheme = url.scheme?.lowercased() ?? ""
        switch scheme {
        case "http", "https":
            break
        case "about", "blob", "data", "javascript":
            return .allow
        default:
            // mailto:, tel:, and app links belong to the system.
            return kind == .linkClick ? .openExternally : .allow
        }

        guard kind != .other else { return .allow }

        if isServer(url) {
            if let id = appID(of: url), id != currentApp, config.entry(for: id) != nil {
                return .switchToApp(id: id, load: isAppRoot(url) ? nil : url)
            }
            return .allow
        }

        // Script navigation to another host stays in the panel; only a user's click goes to the browser.
        guard kind == .linkClick else { return .allow }
        let host = url.host?.lowercased() ?? ""
        if let current = currentPageHost?.lowercased(), current == host { return .allow }
        if (config.stayInAppHosts ?? []).contains(where: { $0.lowercased() == host }) { return .allow }
        return .openExternally
    }
}
