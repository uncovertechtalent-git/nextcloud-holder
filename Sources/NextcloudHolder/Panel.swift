import AppKit
import HolderCore
import WebKit
import os

let log = Logger(subsystem: "io.github.uncovertechtalent-git.nextcloud-holder", category: "panel")

/// One Nextcloud app in its own web view, with the navigation, download and dialog handling it needs.
@MainActor
final class Panel: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    let appID: String
    let webView: WKWebView
    private unowned let controller: HolderWindowController
    /// Count of finished main-frame loads; a kept-alive panel does not grow it on a switch.
    private(set) var finishedLoads = 0
    private var titleObservation: NSKeyValueObservation?

    init(appID: String, controller: HolderWindowController, configuration: WKWebViewConfiguration) {
        self.appID = appID
        self.controller = controller
        self.webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        if #available(macOS 13.3, *) { webView.isInspectable = true }
        titleObservation = webView.observe(\.title) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, self.controller.currentApp == self.appID else { return }
                self.controller.updateTitle()
            }
        }
    }

    // MARK: Routing

    /// Applies the router's decision for a link-style navigation. Returns true when the panel itself should load it.
    func route(_ url: URL, kind: NavigationKind) -> Bool {
        let decision = controller.router.decide(
            url: url, kind: kind, currentApp: appID, currentPageHost: webView.url?.host)
        switch decision {
        case .allow:
            return true
        case .openExternally:
            log.info("open externally: \(url.absoluteString, privacy: .private)")
            controller.externalOpens.append(url)
            if !controller.suppressExternalOpens { NSWorkspace.shared.open(url) }
            return false
        case .switchToApp(let id, let load):
            log.notice(
                "route \(self.appID, privacy: .public) -> \(id, privacy: .public) load=\(load != nil, privacy: .public)"
            )
            controller.show(appID: id, load: load)
            return false
        }
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download)
            return
        }
        // Frames (an office editor in an iframe, for instance) load what they like.
        guard navigationAction.targetFrame?.isMainFrame ?? true, let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let kind: NavigationKind
        switch navigationAction.navigationType {
        case .linkActivated: kind = .linkClick
        // `.other` with no load in flight is page script moving the page (a menu setting `location`);
        // with a load in flight it is a server redirect, which must be left alone.
        case .other where !loadInFlight: kind = .script
        default: kind = .other
        }
        let allowed = route(url, kind: kind)
        // Notice level is kept on disk, so a "my panel reloaded" report can be traced afterwards
        // (`log show --predicate 'subsystem == "<this subsystem>"'`). App ids only, never full URLs.
        log.notice(
            "nav panel=\(self.appID, privacy: .public) type=\(navigationAction.navigationType.rawValue, privacy: .public) kind=\(String(describing: kind), privacy: .public) target=\(self.controller.router.appID(of: url) ?? "-", privacy: .public) allowed=\(allowed, privacy: .public)"
        )
        decisionHandler(allowed ? .allow : .cancel)
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void
    ) {
        if !navigationResponse.canShowMIMEType {
            decisionHandler(.download)
            return
        }
        if navigationResponse.isForMainFrame,
            let http = navigationResponse.response as? HTTPURLResponse,
            let disposition = http.value(forHTTPHeaderField: "Content-Disposition"),
            disposition.lowercased().hasPrefix("attachment")
        {
            decisionHandler(.download)
            return
        }
        decisionHandler(.allow)
    }

    /// True between the start of a provisional navigation and its commit or failure.
    private var loadInFlight = false

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loadInFlight = true
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        loadInFlight = false
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loadInFlight = false
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadInFlight = false
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loadInFlight = false
        finishedLoads += 1
        controller.loadMenuAppsIfNeeded(from: self)
        if controller.currentApp == appID { controller.refreshToolbar() }
        // A login can pass through the identity provider, so remember the login page until an app page loads.
        if isOnLoginPage {
            sawLoginPage = true
        } else if sawLoginPage, let url = webView.url, controller.router.appID(of: url) != nil {
            sawLoginPage = false
            // Logged in here: panels opened before the login still show the login page.
            controller.reloadPanelsOnLoginPage(except: appID)
        }
    }

    private var sawLoginPage = false

    /// True on the server's own login page.
    var isOnLoginPage: Bool { webView.url.map(controller.router.isLoginPage) ?? false }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        log.error("web content process ended in panel \(self.appID, privacy: .public); reloading")
        webView.reload()
    }

    // MARK: New windows

    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url, url.absoluteString != "", url.absoluteString != "about:blank" {
            if route(url, kind: .linkClick) { webView.load(navigationAction.request) }
            return nil
        }
        // window.open() with no URL yet: hand back a hidden web view that reports where it goes.
        let catcher = PopupCatcher(configuration: configuration, panel: self, controller: controller)
        controller.popupCatchers.insert(catcher)
        return catcher.webView
    }

    // MARK: Downloads (to ~/Downloads)

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(
        _ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
        completionHandler: @escaping @MainActor @Sendable (URL?) -> Void
    ) {
        completionHandler(Downloads.uniqueDestination(for: suggestedFilename))
    }

    func downloadDidFinish(_ download: WKDownload) {
        log.info("download finished")
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        log.error("download failed: \(error.localizedDescription, privacy: .public)")
    }

    // MARK: Media, file picker, dialogs

    @available(macOS 12.0, *)
    func webView(
        _ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void
    ) {
        // Camera and microphone for Talk: only the configured server may ask.
        decisionHandler(controller.router.isServerOrigin(host: origin.host, port: origin.port) ? .prompt : .deny)
    }

    func webView(
        _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        guard let window = webView.window else {
            completionHandler(panel.runModal() == .OK ? panel.urls : nil)
            return
        }
        panel.beginSheetModal(for: window) { response in
            completionHandler(response == .OK ? panel.urls : nil)
        }
    }

    func webView(
        _ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable () -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
        completionHandler()
    }

    func webView(
        _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }

    func webView(
        _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
        initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable (String?) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = prompt
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        completionHandler(alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil)
    }
}

/// Catches the first real URL of a `window.open()` that started blank, routes it like a link click
/// from the opening panel, then goes away.
@MainActor
final class PopupCatcher: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    private weak var panel: Panel?
    private weak var controller: HolderWindowController?

    init(configuration: WKWebViewConfiguration, panel: Panel, controller: HolderWindowController) {
        self.webView = WKWebView(frame: .zero, configuration: configuration)
        self.panel = panel
        self.controller = controller
        super.init()
        webView.navigationDelegate = self
        // A window.open() that never navigates would otherwise keep its web view forever.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self else { return }
            self.controller?.popupCatchers.remove(self)
        }
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url, url.absoluteString != "about:blank" else {
            decisionHandler(.allow)
            return
        }
        decisionHandler(.cancel)
        if let panel, panel.route(url, kind: .linkClick) {
            panel.webView.load(URLRequest(url: url))
        }
        controller?.popupCatchers.remove(self)
    }
}

enum Downloads {
    /// `~/Downloads/<name>`, with ` 2`, ` 3` and so on before the extension when the name is taken.
    static func uniqueDestination(for suggested: String) -> URL {
        let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let safe = suggested.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        let name = safe.isEmpty ? "download" : safe
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = dir.appendingPathComponent(name)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let numbered = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            candidate = dir.appendingPathComponent(numbered)
            n += 1
        }
        return candidate
    }
}
