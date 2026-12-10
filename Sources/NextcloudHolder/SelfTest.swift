import AppKit
import HolderCore
import WebKit

/// Keep-alive receipt, run with `HOLDER_SELFTEST_OUT=<dir>`.
///
/// 1. Opens every configured app once and plants a random marker in each page's JavaScript memory
///    (plus a draft value in the first text field, when the page has one).
/// 2. Clicks a link to the second app from inside the first app's page, to prove link routing.
/// 3. Switches through every app again and reads the markers back. A marker survives only if the
///    panel was neither reloaded nor recreated, so a match is the receipt that state is kept.
///
/// Writes `selftest.json` and a PNG snapshot per app into the directory, then quits (exit 0 = pass).
@MainActor
final class SelfTest {
    private let controller: HolderWindowController
    private let outDir: URL
    private var report: [String: Any] = [:]

    init(controller: HolderWindowController, outDir: URL) {
        self.controller = controller
        self.outDir = outDir
    }

    func start() {
        Task { @MainActor in
            let passed = await run()
            exit(passed ? 0 : 1)
        }
    }

    private func run() async -> Bool {
        controller.suppressExternalOpens = true
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let ids = controller.config.apps.map(\.id)
        var planted: [String: [String: Any]] = [:]
        var checks: [[String: Any]] = []
        var allOK = true

        for id in ids {
            controller.show(appID: id)
            await settle(id)
            let panel = controller.panels[id]!
            let marker = "m-\(id)-\(UUID().uuidString.prefix(8))"
            let js = """
                (() => { window.__holderMarker = '\(marker)';
                  const i = document.querySelector('input[type=text], input[type=email], input[type=search], textarea');
                  if (i) { i.value = 'holder-selftest-draft'; }
                  return JSON.stringify({ url: location.href, draftField: !!i }); })()
                """
            let info = await eval(panel.webView, js)
            planted[id] = [
                "marker": marker, "loads": panel.finishedLoads, "view": ObjectIdentifier(panel.webView).hashValue,
                "page": info,
            ]
            await snapshot(panel.webView, name: "1-\(id)")
        }

        // Link routing: a real anchor click in the first app's page, pointing at the second app's root.
        if ids.count >= 2 {
            let first = ids[0]
            let second = ids[1]
            controller.show(appID: first)
            let target = controller.router.appURL(second).absoluteString
            // Prefer the page's own menu entry (Nextcloud's app menu or the Side Menu) so the check
            // covers whatever the menu really does; fall back to a plain link before login.
            let clicked = await eval(
                controller.panels[first]!.webView,
                """
                (() => { const path = new URL('\(target)').pathname.replace(/\\/$/, '');
                  const own = [...document.querySelectorAll('a[href]')].find(a => {
                    const p = new URL(a.href, location.href).pathname.replace(/\\/$/, '').replace('/index.php', '');
                    return p === path && a.getClientRects().length > 0; });
                  if (own) { own.click(); return 'page menu: ' + own.outerHTML.slice(0, 160); }
                  const a = document.createElement('a'); a.href = '\(target)';
                  document.body.appendChild(a); a.click(); a.remove(); return 'synthetic link'; })()
                """)
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            let routed = controller.currentApp == second
            let firstStayed = await eval(controller.panels[first]!.webView, "window.__holderMarker || ''")
            let ok = routed && firstStayed == (planted[first]?["marker"] as? String)
            allOK = allOK && ok
            checks.append([
                "check": "link click in \(first) to \(target) shows the \(second) panel; \(first) page untouched",
                "clicked": clicked, "frontApp": controller.currentApp ?? "", "pass": ok,
            ])
        }

        // Script routing: the page sets location to another app (how a JS menu navigates).
        if ids.count >= 3 {
            let first = ids[0]
            let target = ids[2]
            controller.show(appID: first)
            try? await Task.sleep(nanoseconds: 300_000_000)
            let url = controller.router.appURL(target).absoluteString
            _ = await eval(
                controller.panels[first]!.webView,
                "(() => { setTimeout(() => { window.location.assign('\(url)'); }, 0); return 'assigned'; })()")
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            let routed = controller.currentApp == target
            let firstStayed = await eval(controller.panels[first]!.webView, "window.__holderMarker || ''")
            let ok = routed && firstStayed == (planted[first]?["marker"] as? String)
            allOK = allOK && ok
            checks.append([
                "check":
                    "script location.assign in \(first) to \(url) shows the \(target) panel; \(first) page untouched",
                "frontApp": controller.currentApp ?? "", "pass": ok,
            ])
        }

        // Switch through every app again and read the markers back.
        for id in ids {
            controller.show(appID: id)
            try? await Task.sleep(nanoseconds: 400_000_000)
            let panel = controller.panels[id]!
            let read = await eval(
                panel.webView,
                """
                (() => { const i = document.querySelector('input[type=text], input[type=email], input[type=search], textarea');
                  return JSON.stringify({ marker: window.__holderMarker || null, draft: i ? i.value : null }); })()
                """)
            let readMarker =
                (try? JSONSerialization.jsonObject(with: Data(read.utf8)) as? [String: Any])?["marker"] as? String
            let expected = planted[id]?["marker"] as? String
            let sameView = ObjectIdentifier(panel.webView).hashValue == planted[id]?["view"] as? Int
            let noReload = panel.finishedLoads == planted[id]?["loads"] as? Int
            let ok = readMarker == expected && sameView && noReload
            allOK = allOK && ok
            checks.append([
                "check": "switch back to \(id): marker, web view and load count unchanged",
                "expectedMarker": expected ?? "", "read": read, "sameView": sameView,
                "loadsBefore": planted[id]?["loads"] ?? 0, "loadsAfter": panel.finishedLoads, "pass": ok,
            ])
            await snapshot(panel.webView, name: "2-\(id)")
        }

        // SSO hand-off: when a panel shows the login page with a single-sign-on button (user_oidc), click
        // it and check the panel follows the redirect to the identity provider instead of the browser.
        // Runs last because it navigates that panel away.
        if let id = ids.last, let panel = controller.panels[id] {
            controller.show(appID: id)
            let before = controller.externalOpens.count
            let clicked = await eval(
                panel.webView,
                """
                (() => { const a = document.querySelector('a[href*="/apps/user_oidc/login"]');
                  if (!a) { return 'none'; } a.click(); return a.href; })()
                """)
            if clicked == "none" {
                checks.append(["check": "SSO hand-off", "skipped": "no user_oidc login link on the page"])
            } else {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                await settle(id)
                let landed = panel.webView.url
                let leftServer = landed?.host?.lowercased() != controller.config.server.host?.lowercased()
                let external = controller.externalOpens.count - before
                let ok = leftServer && external == 0
                allOK = allOK && ok
                checks.append([
                    "check": "SSO button in \(id) follows the redirect inside the panel, nothing sent to the browser",
                    "clicked": clicked, "landedHost": landed?.host ?? "", "externalOpens": external,
                    "stayInAppHosts": controller.config.stayInAppHosts ?? [], "pass": ok,
                ])
            }
        }

        report = [
            "server": controller.config.server.absoluteString, "apps": ids,
            "menuApps": controller.router.menuApps.map(\.id), "planted": planted, "checks": checks,
            "pass": allOK, "finished": ISO8601DateFormatter().string(from: Date()),
        ]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: outDir.appendingPathComponent("selftest.json"))
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write(Data("\n".utf8))
        }
        return allOK
    }

    /// Waits until the panel has finished a load and then stayed quiet for two seconds (redirect chains settle).
    private func settle(_ id: String, timeout: TimeInterval = 40) async {
        let deadline = Date().addingTimeInterval(timeout)
        var last = -1
        var quietSince = Date()
        while Date() < deadline {
            let panel = controller.panels[id]!
            let loads = panel.finishedLoads
            if loads != last || panel.webView.isLoading {
                last = loads
                quietSince = Date()
            } else if loads > 0, Date().timeIntervalSince(quietSince) >= 2 {
                return
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    private func eval(_ web: WKWebView, _ js: String) async -> String {
        do {
            let value = try await web.evaluateJavaScript(js)
            return value.map { "\($0)" } ?? ""
        } catch {
            return "error: \(error.localizedDescription)"
        }
    }

    private func snapshot(_ web: WKWebView, name: String) async {
        guard let image = try? await web.takeSnapshot(configuration: nil),
            let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
            let png = rep.representation(using: .png, properties: [:])
        else { return }
        try? png.write(to: outDir.appendingPathComponent("\(name).png"))
    }
}
