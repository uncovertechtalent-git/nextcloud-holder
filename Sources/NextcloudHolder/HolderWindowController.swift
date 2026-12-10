import AppKit
import HolderCore
import WebKit

/// One window that holds a kept-alive panel per Nextcloud app.
///
/// Panels are never removed from the view tree or hidden: the front panel is the top subview and
/// the others sit under it. WebKit therefore keeps treating every panel as visible, so a Talk call,
/// a running upload or an open draft carries on while another app is in front.
@MainActor
final class HolderWindowController: NSWindowController, NSWindowDelegate {
    let config: HolderConfig
    private(set) var router: Router
    /// Called when the menu apps arrive, so the Go menu can list them.
    var onMenuAppsChanged: (() -> Void)?
    private var menuAppsState: MenuAppsState = .notLoaded
    private var menuAppsAttempts = 0

    private enum MenuAppsState { case notLoaded, loading, loaded }
    private(set) var panels: [String: Panel] = [:]
    private(set) var currentApp: String?
    private let container = NSView()
    private let webConfiguration: WKWebViewConfiguration
    /// Popup web views that only exist to catch where a `window.open()` goes.
    var popupCatchers: Set<PopupCatcher> = []
    /// URLs handed to the default browser, newest last (the self-test reads it).
    var externalOpens: [URL] = []
    /// The self-test sets this so a routing check never opens a real browser tab.
    var suppressExternalOpens = false

    init(config: HolderConfig) {
        self.config = config
        self.router = Router(config: config)

        let web = WKWebViewConfiguration()
        // One persistent store for every panel: one login, cookies kept across restarts.
        web.websiteDataStore = .default()
        // Present as Safari so Nextcloud apps (Talk in particular) do not flag an unknown browser.
        web.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        web.preferences.javaScriptCanOpenWindowsAutomatically = true
        web.mediaTypesRequiringUserActionForPlayback = []
        self.webConfiguration = web

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.title = AppDelegate.appName
        window.minSize = NSSize(width: 640, height: 420)
        window.center()
        window.setFrameAutosaveName("HolderMainWindow")
        window.tabbingMode = .disallowed
        container.autoresizingMask = [.width, .height]
        window.contentView = container
        super.init(window: window)
        window.delegate = self
        installToolbar()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Bring an app's panel to the front, creating it on first use. `load` sends the panel to a deep link.
    func show(appID: String, load url: URL? = nil) {
        let panel: Panel
        if let existing = panels[appID] {
            panel = existing
            if let url { panel.webView.load(URLRequest(url: url)) }
        } else {
            panel = Panel(appID: appID, controller: self, configuration: webConfiguration)
            panel.webView.frame = container.bounds
            panel.webView.autoresizingMask = [.width, .height]
            container.addSubview(panel.webView, positioned: .below, relativeTo: nil)
            panels[appID] = panel
            panel.webView.load(URLRequest(url: url ?? router.appURL(appID)))
        }
        currentApp = appID
        // Reorder without removing views from the window, so no panel is ever detached or paused.
        let front = panel.webView
        container.sortSubviews(
            { a, b, ctx in
                let front = Unmanaged<NSView>.fromOpaque(ctx!).takeUnretainedValue()
                if a === front { return .orderedDescending }
                if b === front { return .orderedAscending }
                return .orderedSame
            }, context: Unmanaged.passUnretained(front).toOpaque())
        window?.makeFirstResponder(front)
        updateTitle()
        refreshToolbar()
    }

    func updateTitle() {
        guard let id = currentApp else { return }
        window?.title = router.title(for: id)
        window?.subtitle = panels[id]?.webView.title ?? ""
    }

    /// Reads Nextcloud's app menu once per launch, from a panel that shows a logged-in app page.
    /// An empty or failed answer is retried on later page loads, at most three attempts in all.
    func loadMenuAppsIfNeeded(from panel: Panel) {
        guard config.usesMenuApps, menuAppsState == .notLoaded, menuAppsAttempts < 3,
            let url = panel.webView.url, router.appID(of: url) != nil
        else { return }
        menuAppsState = .loading
        menuAppsAttempts += 1
        let endpoint = router.serverURL("ocs/v2.php/core/navigation/apps", query: "format=json").absoluteString
        let js = """
            const r = await fetch(endpoint, { headers: { 'OCS-APIRequest': 'true', 'Accept': 'application/json' },
                                              credentials: 'same-origin' });
            if (!r.ok) { return ''; }
            return await r.text();
            """
        // WebKit passes each argument to the async function body as a local variable (`endpoint`).
        panel.webView.callAsyncJavaScript(js, arguments: ["endpoint": endpoint], in: nil, in: .page) {
            [weak self] result in
            MainActor.assumeIsolated {
                guard let self else { return }
                let text = (try? result.get()) as? String ?? ""
                let apps = self.router.parseNavigation(Data(text.utf8))
                guard !apps.isEmpty else {
                    self.menuAppsState = .notLoaded
                    return
                }
                self.router.menuApps = apps
                self.menuAppsState = .loaded
                log.notice("menu apps loaded: \(apps.count, privacy: .public)")
                self.onMenuAppsChanged?()
                self.updateTitle()
            }
        }
    }

    func reloadPanelsOnLoginPage(except id: String) {
        for (other, panel) in panels where other != id && panel.isOnLoginPage {
            panel.webView.load(URLRequest(url: router.appURL(other)))
        }
    }

    var currentPanel: Panel? { currentApp.flatMap { panels[$0] } }

    // MARK: Menu actions

    @objc func showAppFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        showWindow(nil)
        show(appID: id)
    }

    @objc func reloadPanel(_ sender: Any?) { currentPanel?.webView.reload() }
    @objc func goBack(_ sender: Any?) { currentPanel?.webView.goBack() }
    @objc func goForward(_ sender: Any?) { currentPanel?.webView.goForward() }
    @objc func zoomIn(_ sender: Any?) { setZoom { $0 + 0.1 } }
    @objc func zoomOut(_ sender: Any?) { setZoom { $0 - 0.1 } }
    @objc func zoomReset(_ sender: Any?) { setZoom { _ in 1.0 } }
    @objc func showMainWindow(_ sender: Any?) { showWindow(nil) }

    private func setZoom(_ change: (CGFloat) -> CGFloat) {
        guard let web = currentPanel?.webView else { return }
        web.pageZoom = min(3.0, max(0.5, change(web.pageZoom)))
    }

    // MARK: Window

    /// Closing the window hides it; the panels stay alive until the app quits.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }
}
