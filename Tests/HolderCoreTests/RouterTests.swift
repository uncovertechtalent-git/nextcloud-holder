import Foundation
import Testing

@testable import HolderCore

private let config = HolderConfig(
    server: URL(string: "https://cloud.example.com")!,
    apps: HolderConfig.defaultApps,
    stayInAppHosts: ["idp.example.com"])
private let router = Router(config: config)

private func url(_ s: String) -> URL { URL(string: s)! }

@Test func appURLAddsAppsPath() {
    #expect(router.appURL("files").absoluteString == "https://cloud.example.com/apps/files/")
    let sub = Router(config: HolderConfig(server: url("https://example.com/nextcloud"), apps: [AppEntry(id: "mail")]))
    #expect(sub.appURL("mail").absoluteString == "https://example.com/nextcloud/apps/mail/")
}

@Test func appIDReadsPlainAndIndexPhpPaths() {
    #expect(router.appID(of: url("https://cloud.example.com/apps/deck/board/4")) == "deck")
    #expect(router.appID(of: url("https://cloud.example.com/index.php/apps/spreed/")) == "spreed")
    #expect(router.appID(of: url("https://cloud.example.com/settings/user")) == nil)
    #expect(router.appID(of: url("https://other.example.com/apps/files/")) == nil)
    #expect(router.appID(of: url("https://cloud.example.com:8443/apps/files/")) == nil)
}

@Test func appIDRespectsServerBasePath() {
    let sub = Router(config: HolderConfig(server: url("https://example.com/nextcloud"), apps: [AppEntry(id: "mail")]))
    #expect(sub.appID(of: url("https://example.com/nextcloud/apps/mail/")) == "mail")
    #expect(sub.appID(of: url("https://example.com/apps/mail/")) == nil)
}

@Test func linkToAnotherAppRootSwitchesWithoutReload() {
    let d = router.decide(
        url: url("https://cloud.example.com/apps/mail/"), kind: .linkClick, currentApp: "files",
        currentPageHost: "cloud.example.com")
    #expect(d == .switchToApp(id: "mail", load: nil))
}

@Test func deepLinkToAnotherAppSwitchesAndLoads() {
    let target = url("https://cloud.example.com/index.php/apps/deck/board/4")
    let d = router.decide(url: target, kind: .linkClick, currentApp: "spreed", currentPageHost: "cloud.example.com")
    #expect(d == .switchToApp(id: "deck", load: target))
    let withQuery = url("https://cloud.example.com/apps/files/?dir=/Docs")
    #expect(
        router.decide(url: withQuery, kind: .linkClick, currentApp: "mail", currentPageHost: nil)
            == .switchToApp(id: "files", load: withQuery))
}

@Test func linkWithinSameAppOrUnlistedAppStays() {
    #expect(
        router.decide(
            url: url("https://cloud.example.com/apps/files/?dir=/x"), kind: .linkClick, currentApp: "files",
            currentPageHost: nil) == .allow)
    // user_oidc login is an /apps/ path but not a configured panel: it must stay put.
    #expect(
        router.decide(
            url: url("https://cloud.example.com/apps/user_oidc/login/1"), kind: .linkClick, currentApp: "files",
            currentPageHost: nil) == .allow)
}

@Test func redirectsAndReloadsAreNeverRouted() {
    #expect(
        router.decide(
            url: url("https://cloud.example.com/apps/mail/"), kind: .other, currentApp: "files", currentPageHost: nil)
            == .allow)
    #expect(
        router.decide(
            url: url("https://anywhere.example.net/authorize"), kind: .other, currentApp: "files",
            currentPageHost: nil) == .allow)
}

@Test func externalLinksLeaveTheHolder() {
    #expect(
        router.decide(
            url: url("https://news.example.org/a"), kind: .linkClick, currentApp: "mail",
            currentPageHost: "cloud.example.com") == .openExternally)
    #expect(
        router.decide(url: url("mailto:a@example.com"), kind: .linkClick, currentApp: "files", currentPageHost: nil)
            == .openExternally)
}

@Test func identityProviderAndCurrentHostStayInApp() {
    #expect(
        router.decide(
            url: url("https://idp.example.com/if/flow/x/"), kind: .linkClick, currentApp: "files",
            currentPageHost: "cloud.example.com") == .allow)
    #expect(
        router.decide(
            url: url("https://sso.example.org/next"), kind: .linkClick, currentApp: "files",
            currentPageHost: "sso.example.org") == .allow)
}

@Test func loginPageIsOnlyTheServerLogin() {
    #expect(router.isLoginPage(url("https://cloud.example.com/login?redirect_url=/apps/files/")))
    #expect(router.isLoginPage(url("https://cloud.example.com/index.php/login")))
    #expect(!router.isLoginPage(url("https://cloud.example.com/apps/other/login")))
    #expect(!router.isLoginPage(url("https://idp.example.com/login")))
    let sub = Router(config: HolderConfig(server: url("https://example.com/nextcloud"), apps: [AppEntry(id: "mail")]))
    #expect(sub.isLoginPage(url("https://example.com/nextcloud/login")))
    #expect(sub.appURL("mail").absoluteString == "https://example.com/nextcloud/apps/mail/")
    let slash = Router(config: HolderConfig(server: url("https://example.com/"), apps: [AppEntry(id: "mail")]))
    #expect(slash.appURL("mail").absoluteString == "https://example.com/apps/mail/")
}

@Test func mediaOriginMustMatchHostAndPort() {
    #expect(router.isServerOrigin(host: "cloud.example.com", port: 0))
    #expect(router.isServerOrigin(host: "Cloud.Example.com", port: 443))
    #expect(!router.isServerOrigin(host: "cloud.example.com", port: 8443))
    #expect(!router.isServerOrigin(host: "evil.example.com", port: 0))
    let custom = Router(config: HolderConfig(server: url("https://c.example.com:8443"), apps: [AppEntry(id: "mail")]))
    #expect(custom.isServerOrigin(host: "c.example.com", port: 8443))
    #expect(!custom.isServerOrigin(host: "c.example.com", port: 9999))
    #expect(!custom.isServerOrigin(host: "c.example.com", port: 0))
    #expect(custom.appURL("mail").absoluteString == "https://c.example.com:8443/apps/mail/")
}

@Test func scriptNavigationToAnotherAppSwitchesPanels() {
    // A menu that sets location (instead of a plain link) must still bring the kept-alive panel forward.
    #expect(
        router.decide(
            url: url("https://cloud.example.com/apps/deck/"), kind: .script, currentApp: "mail",
            currentPageHost: "cloud.example.com") == .switchToApp(id: "deck", load: nil))
    let deep = url("https://cloud.example.com/apps/deck/board/4/card/12")
    #expect(
        router.decide(url: deep, kind: .script, currentApp: "mail", currentPageHost: nil)
            == .switchToApp(id: "deck", load: deep))
}

@Test func scriptNavigationNeverGoesToTheBrowser() {
    #expect(
        router.decide(
            url: url("https://idp.example.org/authorize"), kind: .script, currentApp: "files",
            currentPageHost: "cloud.example.com") == .allow)
    #expect(
        router.decide(
            url: url("https://cloud.example.com/apps/user_oidc/login/1"), kind: .script, currentApp: "files",
            currentPageHost: nil) == .allow)
    #expect(
        router.decide(
            url: url("https://cloud.example.com/apps/files/?dir=/x"), kind: .script, currentApp: "files",
            currentPageHost: nil) == .allow)
}

private let navigationJSON = Data(
    #"""
    {"ocs":{"meta":{"status":"ok"},"data":[
      {"id":"files","name":"Files","href":"/apps/files/"},
      {"id":"news","name":"News","href":"/apps/news/"},
      {"id":"spreed","name":"Talk","href":"https://cloud.example.com/apps/spreed/"},
      {"id":"circles","name":"Teams","href":"/apps/circles/teams"},
      {"id":"ext","name":"External","href":"https://elsewhere.example.org/x"},
      {"id":"news2","name":"Dup","href":"/index.php/apps/news/"}
    ]}}
    """#.utf8)

@Test func navigationParsingTakesServerAppsOnce() {
    let apps = router.parseNavigation(navigationJSON)
    #expect(apps.map(\.id) == ["files", "news", "spreed", "circles"])
    #expect(apps.first { $0.id == "news" }?.name == "News")
    #expect(router.parseNavigation(Data("not json".utf8)).isEmpty)
}

@Test func menuAppsGetPanelsUnlessTurnedOff() {
    var withMenu = router
    withMenu.menuApps = withMenu.parseNavigation(navigationJSON)
    #expect(withMenu.hasPanel("news"))
    #expect(withMenu.title(for: "news") == "News")
    #expect(
        withMenu.decide(
            url: url("https://cloud.example.com/apps/news/"), kind: .linkClick, currentApp: "mail",
            currentPageHost: nil) == .switchToApp(id: "news", load: nil))
    #expect(!router.hasPanel("news"))

    var off = Router(
        config: HolderConfig(server: url("https://cloud.example.com"), apps: [AppEntry(id: "files")], menuApps: false))
    off.menuApps = off.parseNavigation(navigationJSON)
    #expect(!off.hasPanel("news"))
    #expect(off.hasPanel("files"))
}

@Test func serverURLKeepsBasePathAndQuery() {
    let sub = Router(config: HolderConfig(server: url("https://example.com/nextcloud"), apps: [AppEntry(id: "mail")]))
    #expect(
        sub.serverURL("ocs/v2.php/core/navigation/apps", query: "format=json").absoluteString
            == "https://example.com/nextcloud/ocs/v2.php/core/navigation/apps?format=json")
}

@Test func configValidation() throws {
    let good = try HolderConfig.decode(Data(#"{"server":"https://c.example.com","apps":[{"id":"files"}]}"#.utf8))
    #expect(good.resolvedStartApp == "files")
    #expect(throws: ConfigError.noApps) {
        try HolderConfig.decode(Data(#"{"server":"https://c.example.com","apps":[]}"#.utf8))
    }
    #expect(throws: ConfigError.badServer("ftp://c.example.com")) {
        try HolderConfig.decode(Data(#"{"server":"ftp://c.example.com","apps":[{"id":"files"}]}"#.utf8))
    }
    #expect(throws: ConfigError.duplicateAppID("mail")) {
        try HolderConfig.decode(Data(#"{"server":"https://c.example.com","apps":[{"id":"mail"},{"id":"mail"}]}"#.utf8))
    }
    #expect(throws: ConfigError.badAppID("../x")) {
        try HolderConfig.decode(Data(#"{"server":"https://c.example.com","apps":[{"id":"../x"}]}"#.utf8))
    }
}

@Test func configRoundTrips() throws {
    let data = try config.encoded()
    #expect(try HolderConfig.decode(data) == config)
}
