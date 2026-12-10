import AppKit
import HolderCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: HolderWindowController?
    private var selfTest: SelfTest?

    static let appName = "Nextcloud Holder"

    /// `HOLDER_CONFIG` overrides the path; the default sits in Application Support.
    static var configURL: URL {
        if let path = ProcessInfo.processInfo.environment["HOLDER_CONFIG"], !path.isEmpty {
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent(appName, isDirectory: true).appendingPathComponent("config.json")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let config = loadOrCreateConfig() else {
            NSApp.terminate(nil)
            return
        }
        let controller = HolderWindowController(config: config)
        self.controller = controller
        NSApp.mainMenu = MainMenu.build(config: config, target: controller)
        controller.onMenuAppsChanged = { [weak controller] in
            guard let controller else { return }
            NSApp.mainMenu = MainMenu.build(config: config, target: controller)
        }
        controller.showWindow(nil)
        controller.show(appID: config.resolvedStartApp)
        NSApp.activate(ignoringOtherApps: true)

        if let out = ProcessInfo.processInfo.environment["HOLDER_SELFTEST_OUT"], !out.isEmpty {
            let test = SelfTest(controller: controller, outDir: URL(fileURLWithPath: out, isDirectory: true))
            selfTest = test
            test.start()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.showWindow(nil)
        return true
    }

    // MARK: Config

    private func loadOrCreateConfig() -> HolderConfig? {
        let url = Self.configURL
        if let data = try? Data(contentsOf: url) {
            do {
                return try HolderConfig.decode(data)
            } catch {
                fail("The config file at \(url.path) is not valid: \(error)")
                return nil
            }
        }
        guard let server = askForServer() else { return nil }
        let config = HolderConfig(server: server, apps: HolderConfig.defaultApps)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try config.encoded().write(to: url, options: .atomic)
        } catch {
            fail("Could not write \(url.path): \(error)")
            return nil
        }
        return config
    }

    private func askForServer() -> URL? {
        let alert = NSAlert()
        alert.messageText = "Which Nextcloud server?"
        alert.informativeText =
            "Enter the server address. It is saved to \(Self.configURL.path), where you can also change the app list."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = "https://cloud.example.com"
        alert.accessoryView = field
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Quit")
        alert.window.initialFirstResponder = field
        while alert.runModal() == .alertFirstButtonReturn {
            var text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, !text.contains("://") { text = "https://" + text }
            if let url = URL(string: text),
                (try? HolderConfig(server: url, apps: HolderConfig.defaultApps).validate()) != nil
            {
                return url
            }
            alert.informativeText = "\"\(field.stringValue)\" is not an http or https address. Try again."
        }
        return nil
    }

    private func fail(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = Self.appName
        alert.informativeText = message
        alert.runModal()
    }
}
