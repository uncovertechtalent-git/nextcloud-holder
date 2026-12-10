import AppKit
import HolderCore

@MainActor
enum MainMenu {
    static func build(config: HolderConfig, target: HolderWindowController) -> NSMenu {
        let router = target.router
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "About \(AppDelegate.appName)",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Hide \(AppDelegate.appName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(
            withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Quit \(AppDelegate.appName)", action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q")
        add(appMenu, title: AppDelegate.appName, to: main)

        // Without an Edit menu, copy and paste do not reach the web views.
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let pastePlain = edit.addItem(
            withTitle: "Paste and Match Style", action: #selector(NSTextView.pasteAsPlainText(_:)),
            keyEquivalent: "v")
        pastePlain.keyEquivalentModifierMask = [.command, .option, .shift]
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        add(edit, title: "Edit", to: main)

        let view = NSMenu(title: "View")
        item(view, "Reload", #selector(HolderWindowController.reloadPanel(_:)), "r", target)
        item(view, "Back", #selector(HolderWindowController.goBack(_:)), "[", target)
        item(view, "Forward", #selector(HolderWindowController.goForward(_:)), "]", target)
        view.addItem(.separator())
        item(view, "Zoom In", #selector(HolderWindowController.zoomIn(_:)), "=", target)
        item(view, "Zoom Out", #selector(HolderWindowController.zoomOut(_:)), "-", target)
        item(view, "Actual Size", #selector(HolderWindowController.zoomReset(_:)), "0", target)
        add(view, title: "View", to: main)

        let go = NSMenu(title: "Go")
        for (index, app) in config.apps.enumerated() {
            let key = index < 9 ? String(index + 1) : ""
            let entry = item(go, app.displayTitle, #selector(HolderWindowController.showAppFromMenu(_:)), key, target)
            entry.representedObject = app.id
        }
        let extra = router.menuApps.filter { config.entry(for: $0.id) == nil }
        if !extra.isEmpty { go.addItem(.separator()) }
        for app in extra {
            let entry = item(go, app.name, #selector(HolderWindowController.showAppFromMenu(_:)), "", target)
            entry.representedObject = app.id
        }
        add(go, title: "Go", to: main)

        let window = NSMenu(title: "Window")
        window.addItem(
            withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        item(window, "Show Main Window", #selector(HolderWindowController.showMainWindow(_:)), "0", target)
            .keyEquivalentModifierMask = [.command, .option]
        add(window, title: "Window", to: main)
        NSApp.windowsMenu = window

        return main
    }

    @discardableResult
    private static func item(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String, _ target: AnyObject)
        -> NSMenuItem
    {
        let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        entry.target = target
        return entry
    }

    private static func add(_ submenu: NSMenu, title: String, to main: NSMenu) {
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        holder.submenu = submenu
        main.addItem(holder)
    }
}
