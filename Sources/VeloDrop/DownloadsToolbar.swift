import AppKit

private extension NSToolbarItem.Identifier {
    static let sidebar = Self("sidebar")
    static let newDownload = Self("newDownload")
    static let pauseAll = Self("pauseAll")
    static let resumeAll = Self("resumeAll")
    static let limitSpeed = Self("limitSpeed")
    static let quickLook = Self("quickLook")
    static let reveal = Self("reveal")
    static let inspector = Self("inspector")
    static let settings = Self("settings")
    static let search = Self("search")
}

/// The downloads window's toolbar. It is a real AppKit toolbar, so every item
/// takes clicks anywhere in the title bar, the search field behaves like
/// Finder's, and Control-clicking it offers Customize Toolbar and
/// Icon and Text, as in other Mac apps.
@MainActor
final class DownloadsToolbar: NSObject, NSToolbarDelegate, NSSearchFieldDelegate, NSToolbarItemValidation {
    let toolbar = NSToolbar(identifier: "VeloDropLibraryToolbar")
    private let controller: LibraryController
    private let openPreferences: () -> Void
    private var state = MenuState()
    private weak var searchItem: NSSearchToolbarItem?
    private weak var limitGroup: NSToolbarItemGroup?

    init(controller: LibraryController, openPreferences: @escaping () -> Void) {
        self.controller = controller
        self.openPreferences = openPreferences
        super.init()
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
    }

    // MARK: Updates from the app

    /// Called whenever menu state changes, so the toolbar matches the menus.
    func update(_ state: MenuState, search: String) {
        self.state = state
        if let field = searchItem?.searchField, field.stringValue != search, field.currentEditor() == nil {
            field.stringValue = search
        }
        if let group = limitGroup, group.isSelected(at: 0) != state.speedLimitMode {
            group.setSelected(state.speedLimitMode, at: 0)
        }
        toolbar.validateVisibleItems()
    }

    /// ⌘F. Puts the search item back first if the user removed it.
    func focusSearch() {
        if searchItem == nil {
            toolbar.insertItem(withItemIdentifier: .search, at: toolbar.items.count)
        }
        if !toolbar.isVisible { toolbar.isVisible = true }
        searchItem?.beginSearchInteraction()
    }

    // MARK: NSToolbarDelegate

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.sidebar, .flexibleSpace, .newDownload, .limitSpeed, .inspector, .settings, .search]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.sidebar, .newDownload, .pauseAll, .resumeAll, .limitSpeed, .quickLook, .reveal,
         .inspector, .settings, .search, .space, .flexibleSpace]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch identifier {
        case .sidebar:
            let item = button(identifier, symbol: "sidebar.left", label: String(localized: "Sidebar"),
                              help: String(localized: "Show or Hide the Sidebar (⌃⌘S)"), action: #selector(toggleSidebar))
            item.isNavigational = true
            return item
        case .newDownload:
            return button(identifier, symbol: "plus", label: String(localized: "New Download"),
                          help: String(localized: "New Download (⌘N)"), action: #selector(newDownload))
        case .pauseAll:
            return button(identifier, symbol: "pause.circle", label: String(localized: "Pause All"),
                          help: String(localized: "Pause All (⌥⌘.)"), action: #selector(pauseAll))
        case .resumeAll:
            return button(identifier, symbol: "play.circle", label: String(localized: "Resume All"),
                          help: String(localized: "Resume All (⌥⌘/)"), action: #selector(resumeAll))
        case .quickLook:
            return button(identifier, symbol: "eye", label: String(localized: "Quick Look"),
                          help: String(localized: "Quick Look (Space)"), action: #selector(quickLook))
        case .reveal:
            return button(identifier, symbol: "folder", label: String(localized: "Show in Finder"),
                          help: String(localized: "Show in Finder (⌥⌘R)"), action: #selector(reveal))
        case .inspector:
            return button(identifier, symbol: "sidebar.right", label: String(localized: "Details"),
                          help: String(localized: "Show or Hide Details (⌥⌘I)"), action: #selector(toggleInspector))
        case .settings:
            return button(identifier, symbol: "gearshape", label: String(localized: "Settings"),
                          help: String(localized: "Settings (⌘,)"), action: #selector(showSettings))
        case .limitSpeed:
            // A one-segment toggle shows whether the limit is on, like a pressed button.
            let image = NSImage(systemSymbolName: "tortoise", accessibilityDescription: String(localized: "Limit Speed"))
                ?? NSImage()
            let group = NSToolbarItemGroup(itemIdentifier: identifier, images: [image], selectionMode: .selectAny,
                                           labels: [String(localized: "Limit Speed")], target: self,
                                           action: #selector(toggleLimit(_:)))
            group.label = String(localized: "Limit Speed")
            group.paletteLabel = String(localized: "Limit Speed")
            group.toolTip = String(localized: "Limit Speed (⇧⌘T)")
            group.setSelected(state.speedLimitMode, at: 0)
            if flag { limitGroup = group }
            return group
        case .search:
            let item = NSSearchToolbarItem(itemIdentifier: identifier)
            item.label = String(localized: "Search")
            item.paletteLabel = String(localized: "Search")
            item.toolTip = String(localized: "Search Downloads (⌘F)")
            item.preferredWidthForSearchField = 220
            let field = item.searchField
            field.placeholderString = String(localized: "Search Downloads")
            field.sendsSearchStringImmediately = true
            field.delegate = self
            field.target = self
            field.action = #selector(searchChanged(_:))
            field.stringValue = controller.library.search
            if flag { searchItem = item }
            return item
        default:
            return nil
        }
    }

    private func button(_ identifier: NSToolbarItem.Identifier, symbol: String, label: String,
                        help: String, action: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.label = label
        item.paletteLabel = label
        item.toolTip = help
        item.isBordered = true
        item.target = self
        item.action = action
        return item
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch item.itemIdentifier {
        case .pauseAll: state.canPauseAll
        case .resumeAll: state.canResumeAll
        case .quickLook: state.canQuickLook
        case .reveal: state.canReveal
        default: true
        }
    }

    // MARK: Actions

    @objc private func toggleSidebar() { controller.toggleSidebar() }
    @objc private func newDownload() { controller.newDownload() }
    @objc private func pauseAll() { controller.pauseAll() }
    @objc private func resumeAll() { controller.resumeAll() }
    @objc private func quickLook() { controller.toggleQuickLook() }
    @objc private func reveal() { controller.reveal(controller.selection) }
    @objc private func toggleInspector() { controller.toggleInspector() }
    @objc private func showSettings() { openPreferences() }

    @objc private func toggleLimit(_ sender: Any?) {
        let on: Bool
        if let control = sender as? NSSegmentedControl {
            on = control.isSelected(forSegment: 0)
        } else if let group = (sender as? NSToolbarItemGroup) ?? limitGroup {
            on = group.isSelected(at: 0)
        } else {
            on = !state.speedLimitMode
        }
        guard on != state.speedLimitMode else { return }
        controller.setSpeedLimitMode(on)
    }

    // MARK: Search

    @objc private func searchChanged(_ sender: NSSearchField) {
        controller.setSearch(sender.stringValue)
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSSearchField else { return }
        controller.setSearch(field.stringValue)
    }

    /// ↓ or Return moves to the list. Escape clears the search, and a second
    /// Escape returns to the list, as in Mail.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertNewline(_:)):
            controller.focusList(selectFirst: true)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            guard textView.string.isEmpty else { return false }
            controller.focusList(selectFirst: false)
            return true
        default:
            return false
        }
    }
}
