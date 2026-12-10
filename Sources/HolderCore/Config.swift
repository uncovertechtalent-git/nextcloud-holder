import Foundation

/// One Nextcloud app the holder keeps a panel for, identified by its app id (the `<id>` in `/apps/<id>/`).
public struct AppEntry: Codable, Equatable, Sendable {
    public var id: String
    public var title: String?

    public init(id: String, title: String? = nil) {
        self.id = id
        self.title = title
    }

    public var displayTitle: String { title ?? id.prefix(1).uppercased() + id.dropFirst() }
}

/// The holder's config file. Kept generic on purpose: a Windows or Linux shell reads the same JSON.
public struct HolderConfig: Codable, Equatable, Sendable {
    /// Base URL of the Nextcloud server, for example `https://cloud.example.com` or `https://example.com/nextcloud`.
    public var server: URL
    /// The apps that get their own kept-alive panel, in menu order (Cmd+1 is the first).
    public var apps: [AppEntry]
    /// The app shown at launch. Defaults to the first entry of `apps`.
    public var startApp: String?
    /// Hosts other than the server that stay inside the holder when a link is clicked, such as the identity provider.
    public var stayInAppHosts: [String]?
    /// Give every app in Nextcloud's own app menu a kept-alive panel too, not only the apps listed here.
    /// Read from the server's navigation API after login. Defaults to true.
    public var menuApps: Bool?

    public init(
        server: URL, apps: [AppEntry], startApp: String? = nil, stayInAppHosts: [String]? = nil,
        menuApps: Bool? = nil
    ) {
        self.server = server
        self.apps = apps
        self.startApp = startApp
        self.stayInAppHosts = stayInAppHosts
        self.menuApps = menuApps
    }

    public var usesMenuApps: Bool { menuApps ?? true }

    public static let defaultApps: [AppEntry] = [
        AppEntry(id: "files", title: "Files"),
        AppEntry(id: "mail", title: "Mail"),
        AppEntry(id: "calendar", title: "Calendar"),
        AppEntry(id: "deck", title: "Deck"),
        AppEntry(id: "spreed", title: "Talk"),
        AppEntry(id: "notes", title: "Notes"),
    ]

    public var resolvedStartApp: String {
        if let start = startApp, apps.contains(where: { $0.id == start }) { return start }
        return apps[0].id
    }

    public func entry(for id: String) -> AppEntry? { apps.first { $0.id == id } }
}

public enum ConfigError: Error, Equatable, CustomStringConvertible {
    case badServer(String)
    case noApps
    case badAppID(String)
    case duplicateAppID(String)

    public var description: String {
        switch self {
        case .badServer(let s): return "server must be an http or https URL with a host, got \"\(s)\""
        case .noApps: return "apps must list at least one Nextcloud app"
        case .badAppID(let id): return "app id \"\(id)\" may hold only a-z, 0-9, _ and -"
        case .duplicateAppID(let id): return "app id \"\(id)\" is listed twice"
        }
    }
}

extension HolderConfig {
    public static func decode(_ data: Data) throws -> HolderConfig {
        let config = try JSONDecoder().decode(HolderConfig.self, from: data)
        try config.validate()
        return config
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    public func validate() throws {
        guard let scheme = server.scheme?.lowercased(), scheme == "https" || scheme == "http",
            let host = server.host, !host.isEmpty
        else { throw ConfigError.badServer(server.absoluteString) }
        guard !apps.isEmpty else { throw ConfigError.noApps }
        var seen = Set<String>()
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789_-")
        for app in apps {
            guard !app.id.isEmpty, app.id.allSatisfy({ allowed.contains($0) }) else {
                throw ConfigError.badAppID(app.id)
            }
            guard seen.insert(app.id).inserted else { throw ConfigError.duplicateAppID(app.id) }
        }
    }
}
