import AppKit

/// Back, Forward and Reload in the window toolbar. They act on the panel in front.
extension NSToolbarItem.Identifier {
    static let holderBack = NSToolbarItem.Identifier("holder.back")
    static let holderForward = NSToolbarItem.Identifier("holder.forward")
    static let holderReload = NSToolbarItem.Identifier("holder.reload")
}

extension HolderWindowController: NSToolbarDelegate, NSToolbarItemValidation {
    func installToolbar() {
        let toolbar = NSToolbar(identifier: "HolderToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window?.toolbar = toolbar
        window?.toolbarStyle = .unifiedCompact
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.holderBack, .holderForward, .holderReload]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.target = self
        item.isBordered = true
        switch itemIdentifier {
        case .holderBack:
            configure(item, label: "Back", symbol: "chevron.left", action: #selector(goBack(_:)))
        case .holderForward:
            configure(item, label: "Forward", symbol: "chevron.right", action: #selector(goForward(_:)))
        case .holderReload:
            configure(item, label: "Reload", symbol: "arrow.clockwise", action: #selector(reloadPanel(_:)))
        default:
            return nil
        }
        return item
    }

    private func configure(_ item: NSToolbarItem, label: String, symbol: String, action: Selector) {
        item.label = label
        item.toolTip = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.action = action
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        guard let web = currentPanel?.webView else { return false }
        switch item.itemIdentifier {
        case .holderBack: return web.canGoBack
        case .holderForward: return web.canGoForward
        default: return true
        }
    }

    /// Re-check Back and Forward after a panel switch or a finished load.
    func refreshToolbar() {
        window?.toolbar?.validateVisibleItems()
    }
}
