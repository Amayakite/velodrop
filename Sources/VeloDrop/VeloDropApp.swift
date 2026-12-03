import AppKit
import SwiftUI
import VeloCore

@main
struct VeloDropApp: App {
    @NSApplicationDelegateAdaptor(AppLifecycle.self) private var lifecycle

    var body: some Scene {
        Settings { EmptyView() }
            .commands {
                VeloDropCommands(controller: lifecycle.controller, signal: lifecycle.menuSignal,
                                 openPreferences: { lifecycle.openPreferences() },
                                 openUpdates: { lifecycle.openUpdates() },
                                 openDownloads: { lifecycle.openDownloads() })
            }

    }
}

@MainActor
final class AppLifecycle: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model: DownloadModel
    let library: LibraryState
    let controller: LibraryController
    let menuSignal = MenuSignal()
    private var events: LibraryEvents?
    private var toolbar: DownloadsToolbar?
    private var statusItem: NSStatusItem?
    private weak var foregroundWindow: NSWindow?
    private var downloadsWindow: NSWindow?

    private var popover: NSPopover?
    private var suggestionPanel: NSPanel?
    private var suggestionID: String?
    private let dockProgress = DockProgressView()

    override init() {
        let model = DownloadModel()
        let library = LibraryState()
        self.model = model
        self.library = library
        controller = LibraryController(model: model, library: library)
        super.init()
    }

    /// Keeps the menu bar's enabled items and checkmarks current.
    private func observeMenuState() {
        withObservationTracking {
            refreshMenuState()
        } onChange: { [weak self] in
            DispatchQueue.main.async { self?.observeMenuState() }
        }
    }

    private func refreshMenuState() {
        let state = controller.menuState()
        if state != menuSignal.state { menuSignal.state = state }
        toolbar?.update(state, search: library.search)
    }

    /// Right-click on the Dock icon.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle: String(localized: "New Download…"), action: #selector(dockNewDownload), keyEquivalent: "")
        menu.addItem(.separator())
        if model.userTransfers.contains(where: { $0.state.running }) {
            menu.addItem(withTitle: String(localized: "Pause All"), action: #selector(dockPauseAll), keyEquivalent: "")
        }
        if model.userTransfers.contains(where: { $0.state == .paused && $0.url != nil }) {
            menu.addItem(withTitle: String(localized: "Resume All"), action: #selector(dockResumeAll), keyEquivalent: "")
        }
        let limit = menu.addItem(withTitle: String(localized: "Limit Speed"), action: #selector(dockToggleLimit), keyEquivalent: "")
        limit.state = model.speedLimitMode ? .on : .off
        for item in menu.items { item.target = self }
        return menu
    }

    @objc private func dockNewDownload() { controller.newDownload() }
    @objc private func dockPauseAll() { controller.pauseAll() }
    @objc private func dockResumeAll() { controller.resumeAll() }
    @objc private func dockToggleLimit() { controller.setSpeedLimitMode(!model.speedLimitMode) }

    private func updateStatusItem() {
        withObservationTracking {
            let progress = model.overallProgress
            statusItem?.button?.image = progress.map(StatusIcon.progress)
                ?? StatusIcon.idle(active: model.activeCount > 0)
            statusItem?.button?.toolTip = "VeloDrop · " + Format.rate(model.rate)
            updateDock(activeCount: model.activeCount, progress: progress)
            // The window subtitle shows what is happening, as Mail shows unread mail.
            downloadsWindow?.subtitle = model.activeCount > 0
                ? String(localized: "\(model.activeCount) active · \(Format.rate(model.rate))") : ""
        } onChange: { [weak self] in
            DispatchQueue.main.async { self?.updateStatusItem() }
        }
    }

    /// Adds or removes the menu bar icon to match Settings. The Dock icon
    /// always stays, so VeloDrop can still be reached without it.
    private func syncStatusItem() {
        let wanted = UserDefaults.standard.object(forKey: "showMenuBarIcon") as? Bool ?? true
        if wanted, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            statusItem = item
            item.button?.target = self
            item.button?.action = #selector(statusItemClicked)
            item.button?.image = model.overallProgress.map(StatusIcon.progress)
                ?? StatusIcon.idle(active: model.activeCount > 0)
        } else if !wanted, let item = statusItem {
            popover?.performClose(nil)
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    private func updateDock(activeCount: Int, progress: Double?) {
        let tile = NSApp.dockTile
        let defaults = UserDefaults.standard
        let showsBadge = defaults.object(forKey: "dockBadge") as? Bool ?? true
        let showsProgress = defaults.object(forKey: "dockProgress") as? Bool ?? true
        tile.badgeLabel = showsBadge && activeCount > 0 ? "\(activeCount)" : nil
        if let progress, showsProgress {
            dockProgress.progress = progress
            if tile.contentView !== dockProgress {
                dockProgress.frame = NSRect(origin: .zero, size: tile.size)
                tile.contentView = dockProgress
            }
        } else if tile.contentView != nil {
            tile.contentView = nil
        }
        tile.display()
    }

    @objc private func statusItemClicked() {
        if let confirmationWindow {
            present(confirmationWindow)
            return
        }
        if let popover, popover.isShown {
            popover.performClose(nil)
            return
        }
        guard let button = statusItem?.button else { return }
        let panel = NSPopover()
        panel.behavior = .transient
        panel.animates = true
        let content = NSHostingController(rootView: MenuBarPanel(
            model: model,
            openDownloads: { [weak self, weak panel] in panel?.performClose(nil); self?.openDownloads() },
            openPreferences: { [weak self, weak panel] in panel?.performClose(nil); self?.openPreferences() },
            showProgress: { [weak self, weak panel] id in panel?.performClose(nil); self?.openProgress(id) },
            newDownload: { [weak self, weak panel] in panel?.performClose(nil); self?.controller.newDownload() }
        ).vdThemed())
        // Let the popover follow the panel's height as downloads come and go.
        content.sizingOptions = .preferredContentSize
        panel.contentViewController = content
        popover = panel
        panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        panel.contentViewController?.view.window?.makeKey()
    }

    private func observeSiteSuggestion() {
        withObservationTracking {
            _ = model.siteSuggestion
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                self?.updateSuggestionPanel()
                self?.observeSiteSuggestion()
            }
        }
    }

    /// Shows the "keep this site in the browser" question in a small floating
    /// panel that does not take focus from the browser the user just returned to.
    private func updateSuggestionPanel() {
        guard let suggestion = model.siteSuggestion else {
            suggestionPanel?.close()
            suggestionPanel = nil
            suggestionID = nil
            return
        }
        guard suggestionID != suggestion.id else { return }
        suggestionPanel?.close()
        suggestionID = suggestion.id
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 180),
                            styleMask: [.titled, .closable, .nonactivatingPanel, .fullSizeContentView],
                            backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.delegate = self
        let hosting = NSHostingController(rootView: SiteSuggestionView(suggestion: suggestion, model: model).vdThemed())
        panel.contentViewController = hosting
        hosting.view.layoutSubtreeIfNeeded()
        let size = hosting.view.fittingSize
        if size.width > 1, size.height > 1 { panel.setContentSize(size) }
        let screen = activeScreen().visibleFrame
        panel.setFrameOrigin(NSPoint(x: screen.maxX - panel.frame.width - 18,
                                     y: screen.maxY - panel.frame.height - 18))
        suggestionPanel = panel
        panel.orderFrontRegardless()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if let foregroundWindow, foregroundWindow.isVisible { foregroundWindow.makeKeyAndOrderFront(nil) }
    }

    private var welcomeWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var confirmationWindow: NSWindow?
    private var confirmingID: UUID?
    private var confirmationUpdatePending = false
    private var progressWindows: [UUID: NSWindow] = [:]

    private func scheduleConfirmationUpdate() {
        guard !confirmationUpdatePending else { return }
        confirmationUpdatePending = true
        // Finish the current button/keyboard event before moving key-window focus.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.confirmationUpdatePending = false
            self.updateConfirmationWindow()
        }
    }

    private func updateConfirmationWindow() {
        guard let item = model.confirmation else {
            let previous = confirmationWindow
            confirmationWindow = nil
            confirmingID = nil
            previous?.close()
            return
        }
        if let window = confirmationWindow {
            if confirmingID != item.id {
                // Keep the key window on the current Space while advancing the queue.
                window.makeFirstResponder(nil)
                let host = NSHostingController(rootView: DownloadConfirmationView(transfer: item, model: model)
                    .id(item.id).vdThemed())
                window.contentViewController = host
                host.view.layoutSubtreeIfNeeded()
                let size = host.view.fittingSize
                if size.width > 1 && size.height > 1 { window.setContentSize(size) }
            }
        } else {
            confirmationWindow = makeWindow(title: String(localized: "Confirm Download")) {
                DownloadConfirmationView(transfer: item, model: model).id(item.id)
            }
            confirmationWindow?.titleVisibility = .hidden
            confirmationWindow?.titlebarAppearsTransparent = true
        }
        confirmingID = item.id
        present(confirmationWindow)
    }

    func openProgress(_ id: UUID) {
        if progressWindows[id] == nil {
            let window = makeWindow(title: String(localized: "Download Progress")) {
                DownloadProgressView(id: id, model: model)
            }
            // Stack simultaneous progress windows instead of hiding them
            // exactly under each other.
            let step = CGFloat(progressWindows.count % 5) * 26
            window.setFrameOrigin(NSPoint(x: window.frame.origin.x + step,
                                          y: window.frame.origin.y - step))
            progressWindows[id] = window
        }
        present(progressWindows[id])
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === suggestionPanel {
            model.answerSiteSuggestion(.keepUsingVeloDrop)
            return false
        }
        if sender === confirmationWindow {
            if let item = model.confirmation, item.id == confirmingID { model.useBrowser(item) }
            return false
        }
        return true
    }


    func applicationDidFinishLaunching(_ notification: Notification) {
        let background = ProcessInfo.processInfo.environment["VELODROP_BACKGROUND_LAUNCH"] == "1"
        if model.duplicateInstance {
            if !background {
                let identifier = Bundle.main.bundleIdentifier ?? BundleLayout.identifier
                NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
                    .first { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }?
                    .activate(options: [.activateAllWindows])
            }
            NSApp.terminate(nil)
            return
        }
        NSApp.setActivationPolicy(.regular)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(openSettingsFromBridge),
            name: Notification.Name("com.amayakite.velodrop.openSettings"), object: nil)
        let settingsRequest = workspaceOpenSettingsRequest()
        syncStatusItem()
        updateStatusItem()
        observeSiteSuggestion()
        updateSuggestionPanel()
        controller.openProgress = { [weak self] id in self?.openProgress(id) }
        controller.showWindow = { [weak self] in self?.openDownloads() }
        controller.focusSearchField = { [weak self] in self?.toolbar?.focusSearch() }
        ThemeStore.shared.applyAppearance()
        let events = LibraryEvents(controller: controller)
        events.install()
        self.events = events
        observeMenuState()
        // Dock and menu bar settings live in UserDefaults; apply them when they change.
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.syncStatusItem()
                self.updateDock(activeCount: self.model.activeCount, progress: self.model.overallProgress)
            }
        }
        // Some menu items depend on time or on which window is in front,
        // which observation does not see. Check again when that can change.
        for name in [NSApplication.didBecomeActiveNotification, NSWindow.didBecomeKeyNotification,
                     NSMenu.didBeginTrackingNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshMenuState() }
            }
        }
        Notifier.shared.configure()
        Notifier.shared.onShow = { [weak self] id in self?.openProgress(id) }
        Notifier.shared.onOpen = { [weak self] id in
            guard let self, let item = self.model.transfers.first(where: { $0.id == id }) else { return }
            self.model.openFile(item)
        }
        Notifier.shared.onReveal = { [weak self] id in
            guard let self, let item = self.model.transfers.first(where: { $0.id == id }) else { return }
            self.model.reveal(item)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.model.onConfirmationChanged = { [weak self] in self?.scheduleConfirmationUpdate() }
            self.model.onProgress = { [weak self] id in self?.openProgress(id) }
            self.model.onTerminalIntake = { [weak self] in self?.openDownloads() }
            self.model.onBrowserIntake = { [weak self] in
                guard let self else { return }
                if self.model.confirmation != nil { self.scheduleConfirmationUpdate() }
                else { self.openDownloads() }
            }
            if self.model.confirmation != nil { self.scheduleConfirmationUpdate() }
            self.model.showPendingIntake()
            if settingsRequest {
                self.openDownloads()
                self.openBrowserPreferences()
            } else if !background && self.model.confirmation == nil {
                self.openDownloads()
                if !UserDefaults.standard.bool(forKey: "welcomeCompleted") { self.openWelcome() }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let confirmationWindow { present(confirmationWindow) }
        else { openDownloads() }
        return false
    }

    @objc private func openSettingsFromBridge() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // The bridge only writes the flag when the app is not running; a
            // running app can receive a stale one after an interrupted launch.
            try? FileManager.default.removeItem(
                at: self.model.workspace.root.appendingPathComponent("open-settings"))
            self.openBrowserPreferences()
        }
    }

    private func workspaceOpenSettingsRequest() -> Bool {
        let flag = model.workspace.root.appendingPathComponent("open-settings")
        guard FileManager.default.fileExists(atPath: flag.path) else { return false }
        try? FileManager.default.removeItem(at: flag)
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        DistributedNotificationCenter.default().removeObserver(self)
        model.shutdown()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        progressWindows = progressWindows.filter { $0.value !== window }
        if window === downloadsWindow {
            downloadsWindow = nil
            library.quickLookURL = nil
            DispatchQueue.main.async { [weak self] in self?.refreshMenuState() }
        }
        if window === settingsWindow { settingsWindow = nil }
        if window === welcomeWindow { welcomeWindow = nil }
    }

    func openWelcome() {
        if welcomeWindow == nil {
            welcomeWindow = makeWindow(title: "VeloDrop") {
                WelcomeView(model: model, openBrowserPreferences: openBrowserPreferences) { [weak self] in
                    UserDefaults.standard.set(true, forKey: "welcomeCompleted")
                    self?.welcomeWindow?.close()
                    self?.openDownloads()
                }
            }
            welcomeWindow?.titleVisibility = .hidden
            welcomeWindow?.titlebarAppearsTransparent = true
        }
        present(welcomeWindow)
    }

    func openUpdates() {
        openPreferences()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            NotificationCenter.default.post(name: .velodropCheckForUpdates, object: nil)
        }
    }

    func openPreferences() {
        openPreferences(showBrowsers: false)
    }

    private func openBrowserPreferences() {
        openPreferences(showBrowsers: true)
    }

    private func openPreferences(showBrowsers: Bool) {
        if settingsWindow == nil {
            settingsWindow = makeWindow(title: String(localized: "VeloDrop Settings")) {
                PreferencesView(model: model, library: library, showBrowsers: showBrowsers)
            }
        } else if showBrowsers {
            NotificationCenter.default.post(name: .velodropOpenBrowserSettings, object: nil)
        }
        present(settingsWindow)
    }

    func openDownloads() {
        if downloadsWindow == nil {
            downloadsWindow = makeWindow(title: "VeloDrop",
                                         contentSize: NSSize(width: 1100, height: 728)) {
                DownloadsPanel(model: model, library: library, controller: controller,
                               openPreferences: openPreferences, openBrowserPreferences: openBrowserPreferences)
                    .frame(minWidth: 820, minHeight: 540)
            }
            downloadsWindow?.styleMask.insert(.resizable)
            // A real toolbar: its buttons take clicks anywhere in the title
            // bar, and the rest of the title bar still drags the window.
            let toolbar = DownloadsToolbar(controller: controller, openPreferences: { [weak self] in
                self?.openPreferences()
            })
            self.toolbar = toolbar
            downloadsWindow?.toolbar = toolbar.toolbar
            downloadsWindow?.toolbarStyle = .unified
            downloadsWindow?.titlebarSeparatorStyle = .line
            downloadsWindow?.contentMinSize = NSSize(width: 820, height: 540)
            // Reopen where the user left the window, at the size they chose.
            downloadsWindow?.setFrameAutosaveName("VeloDropDownloads")
            downloadsWindow?.setFrameUsingName("VeloDropDownloads")
        }
        controller.window = downloadsWindow
        present(downloadsWindow)
        refreshMenuState()
    }

    private func makeWindow<Content: View>(title: String, contentSize: NSSize? = nil,
                                          @ViewBuilder content: () -> Content) -> NSWindow {
        let hosting = NSHostingController(rootView: content().vdThemed())
        let window = NSWindow(contentViewController: hosting)

        // SwiftUI does not have a usable fitting size until its hosting view has been
        // laid out. Sizing and centering the window before that happens leaves a
        // one-point window pinned to the top-right corner of the screen.
        hosting.view.layoutSubtreeIfNeeded()
        let fitted = hosting.view.fittingSize
        if let contentSize {
            window.setContentSize(contentSize)
        } else if fitted.width > 1, fitted.height > 1 {
            window.setContentSize(fitted)
        }

        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.tabbingMode = .disallowed
        center(window, on: activeScreen())
        return window
    }

    private func activeScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) {
            return screen
        }
        return NSApp.keyWindow?.screen ?? NSScreen.main ?? NSScreen.screens[0]
    }

    private func center(_ window: NSWindow, on screen: NSScreen) {
        let visible = screen.visibleFrame
        let size = window.frame.size
        let origin = NSPoint(x: visible.midX - size.width / 2,
                             y: visible.midY - size.height / 2)
        window.setFrameOrigin(origin)
    }

    private func present(_ window: NSWindow?) {
        guard let window else { return }
        foregroundWindow = window
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        // Browser capture explicitly requests a foreground dialog, including repeated
        // handoffs after Edge became active again.
        NSApp.activate(ignoringOtherApps: true)
    }
}
