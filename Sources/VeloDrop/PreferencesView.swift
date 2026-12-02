import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VeloCore

private enum PreferencesSection: String, CaseIterable, Identifiable {
    case general, appearance, downloads, browsers, network
    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .downloads: "Downloads"
        case .browsers: "Browsers"
        case .network: "Network"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .downloads: "arrow.down.circle"
        case .browsers: "puzzlepiece.extension"
        case .network: "network"
        }
    }

    var tint: Color {
        switch self {
        case .general: .secondary
        case .appearance: VD.pink
        case .downloads: VD.accent
        case .browsers: VD.teal
        case .network: VD.purple
        }
    }

    var subtitle: LocalizedStringKey {
        switch self {
        case .general: "Choose where files are saved and what happens after a download."
        case .appearance: "Choose light or dark, the accent color, how the download list looks, and mouse and trackpad gestures."
        case .downloads: "Control the queue, connections, and browser confirmations."
        case .browsers: "Connect the VeloDrop extension to Chrome, Edge, Brave, Vivaldi, or Firefox and review takeover rules."
        case .network: "Set a global bandwidth limit and review proxy behavior."
        }
    }
}

struct PreferencesView: View {
    @Bindable var model: DownloadModel
    @State private var message: String?
    @State private var error = false
    @State private var checkingUpdate = false
    @State private var updateMessage: String?
    @State private var section: PreferencesSection
    @State private var choosingFolder = false
    @State private var connections: [BrowserID: BrowserConnection] = [:]
    @State private var verified: [BrowserID: BrowserConnection] = [:]
    @State private var setupBrowser: SupportedBrowser?
    @State private var setupError: String?
    @State private var disconnectConfirmation: SupportedBrowser?
    @State private var browserSetupVersion = 0
    @State private var includeShortCommand = false
    @State private var terminalMessage: String?
    @State private var terminalError = false
    @State private var newSite = ""
    @State private var newSiteMode: SiteMode = .browser
    @AppStorage("deleteFilesByDefault") private var deleteFiles = true
    @AppStorage("playCompletionSound") private var playSound = false
    @AppStorage("swipeActions") private var swipeActions = true
    @AppStorage("scrollToZoom") private var scrollToZoom = true
    @AppStorage("showThumbnails") private var showThumbnails = true
    @AppStorage("dockProgress") private var dockProgress = true
    @AppStorage("dockBadge") private var dockBadge = true
    @AppStorage("showMenuBarIcon") private var showMenuBarIcon = true
    @AppStorage("doubleClickAction") private var doubleClickAction = DoubleClickAction.open.rawValue
    @State private var choosingTypeFolder: FileCategory?
    @Bindable private var theme = ThemeStore.shared
    private let library: LibraryState?

    init(model: DownloadModel, library: LibraryState? = nil, showBrowsers: Bool = false) {
        self.model = model
        self.library = library
        // Reopen on the section the user looked at last.
        let last = PreferencesSection(rawValue: UserDefaults.standard.string(forKey: "settingsSection") ?? "")
        _section = State(initialValue: showBrowsers ? .browsers : last ?? .general)
    }

    private var signedFirefoxExtension: URL? {
        Bundle.main.url(forResource: "VeloDrop-Firefox", withExtension: "xpi")
    }

    private var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().overlay(VD.hairline)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    switch section {
                    case .general: general
                    case .appearance: appearanceSection
                    case .downloads: downloads
                    case .browsers: browsers
                    case .network: network
                    }
                    if let message {
                        Label(message, systemImage: error ? "exclamationmark.circle" : "checkmark.circle")
                            .font(.system(size: 11.5))
                            .foregroundStyle(error ? VD.orange : VD.green)
                            .padding(.horizontal, 2)
                    }
                }
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 680, height: 660)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear(perform: refreshConnections)
        .onReceive(NotificationCenter.default.publisher(for: .velodropCheckForUpdates)) { _ in
            section = .general
            checkForUpdates()
        }
        .onReceive(NotificationCenter.default.publisher(for: .velodropOpenBrowserSettings)) { _ in
            section = .browsers
            refreshConnections()
        }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { _ in
            if section == .browsers { refreshConnections() }
        }
        .onChange(of: model.testingBrowser) { refreshConnections() }
        .onChange(of: section) { _, value in UserDefaults.standard.set(value.rawValue, forKey: "settingsSection") }
        .sheet(item: $setupBrowser) { browser in browserSetup(browser) }
        .confirmationDialog("Disconnect Browser?", isPresented: Binding(
            get: { disconnectConfirmation != nil },
            set: { if !$0 { disconnectConfirmation = nil } }
        ), presenting: disconnectConfirmation) { browser in
            Button("Disconnect", role: .destructive) { disconnect(browser) }
        } message: { browser in
            Text("VeloDrop will stop receiving downloads from \(browser.name).")
        }
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            do { model.defaultFolder = try result.get().path }
            catch { model.notice = error.localizedDescription }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings")
                .font(.system(size: 17, weight: .bold))
                .padding(.horizontal, 16)
                .padding(.top, 18)
                .padding(.bottom, 14)
            VStack(spacing: 2) {
                ForEach(PreferencesSection.allCases) { item in
                    Button {
                        section = item
                        message = nil
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(section == item ? .white : item.tint)
                                .frame(width: 17)
                            Text(item.title)
                                .font(.system(size: 12, weight: section == item ? .semibold : .regular))
                                .foregroundStyle(section == item ? .white : .primary)
                            Spacer()
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 31)
                        .background {
                            if section == item {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(VD.accentGradient)
                                    .shadow(color: VD.accent.opacity(0.20), radius: 4, x: 0, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.vdPlain)
                }
            }
            .padding(.horizontal, 8)
            Spacer()
            VStack(alignment: .leading, spacing: 2) {
                Text("Version")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.tertiary)
                Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(16)
        }
        .frame(width: 172)
        .background(VisualEffectBackground(material: .sidebar))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(section.title)
                .font(.system(size: 21, weight: .bold))
            Text(section.subtitle)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 2)
    }

    private var general: some View {
        VStack(spacing: 12) {
            settingsCard("Storage", symbol: "externaldrive") {
                HStack(spacing: 10) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(VD.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Save files to")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Text(model.defaultFolder)
                            .font(.system(size: 11.5, design: .monospaced))
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    Button("Choose Folder…") { choosingFolder = true }
                        .buttonStyle(VDSecondaryButtonStyle(compact: true))
                }
            }
            settingsCard("After Download", symbol: "sparkles") {
                VStack(spacing: 0) {
                    toggleRow("Show a notification when downloads finish", isOn: $model.notifyWhenFinished)
                    Divider().overlay(VD.hairline).padding(.leading, 24)
                    toggleRow("Play a sound when downloads finish", isOn: $playSound)
                    Divider().overlay(VD.hairline).padding(.leading, 24)
                    toggleRow("Show window after takeover", isOn: $model.showWindowOnCapture)
                    Divider().overlay(VD.hairline).padding(.leading, 24)
                    toggleRow("Keep the Mac awake while downloading", isOn: $model.preventSleep)
                }
            }
            settingsCard("Delete", symbol: "trash") {
                VStack(alignment: .leading, spacing: 7) {
                    toggleRow("Select file deletion by default", isOn: $deleteFiles)
                    Text("Files will be moved to Trash. Active downloads will be stopped.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 24)
                }
            }
            settingsCard("Terminal", symbol: "terminal") {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Run velodrop from Terminal to download directly.")
                        .font(.system(size: 12.5))
                    HStack {
                        Toggle("Also install vd", isOn: $includeShortCommand)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12.5))
                        Spacer()
                        Button("Install Terminal Command", action: installTerminalCommand)
                            .buttonStyle(VDSecondaryButtonStyle(compact: true))
                    }
                    Text("Commands are installed in ~/.local/bin. Add this directory to your shell’s PATH if needed.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let terminalMessage {
                        Text(terminalMessage)
                            .font(.system(size: 11.5))
                            .foregroundStyle(terminalError ? VD.orange : VD.green)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            settingsCard("Application", symbol: "app.badge") {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("VeloDrop \(currentVersion)")
                                .font(.system(size: 12.5, weight: .medium))
                                .monospacedDigit()
                            Text("Updates replace the running version and reopen the app automatically.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(checkingUpdate ? "Checking…" : "Check for Updates…", action: checkForUpdates)
                            .buttonStyle(VDSecondaryButtonStyle(compact: true))
                            .disabled(checkingUpdate)
                    }
                    if let updateMessage {
                        Text(updateMessage)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func installTerminalCommand() {
        do {
            let installedShortcut = try TerminalCommandInstaller.install(
                in: Bundle.main.bundleURL, includeShortCommand: includeShortCommand)
            terminalError = includeShortCommand && !installedShortcut
            if installedShortcut {
                terminalMessage = String(localized: "Installed velodrop and vd.")
            } else if includeShortCommand {
                terminalMessage = String(localized: "Installed velodrop. The name vd is already in use.")
            } else {
                terminalMessage = String(localized: "Installed velodrop.")
            }
        } catch {
            terminalError = true
            terminalMessage = error.localizedDescription
        }
    }

    private var downloads: some View {
        VStack(spacing: 12) {
            settingsCard("Queue", symbol: "list.number") {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Text("Simultaneous downloads")
                            .font(.system(size: 12.5))
                        Spacer()
                        Stepper(value: $model.simultaneousDownloads, in: 1...10) {
                            Text("\(model.simultaneousDownloads)")
                                .font(.system(size: 12.5, weight: .medium))
                                .monospacedDigit()
                                .frame(width: 20)
                        }
                        .fixedSize()
                    }
                    .padding(.vertical, 5)
                    Divider().overlay(VD.hairline)
                    HStack(spacing: 10) {
                        Text("Connections per file")
                            .font(.system(size: 12.5))
                        Spacer()
                        Picker("Connections per file", selection: $model.maxConnections) {
                            ForEach(1...16, id: \.self) { Text("\($0)").tag($0) }
                        }
                        .labelsHidden()
                        .menuStyle(.borderlessButton)
                        .frame(width: 70)
                    }
                    .padding(.vertical, 5)
                }
            }
            settingsCard("Files", symbol: "doc.on.doc") {
                HStack(spacing: 10) {
                    Text("If a file already exists")
                        .font(.system(size: 12.5))
                    Spacer()
                    Picker("If a file already exists", selection: $model.existingFilePolicy) {
                        Text("Keep both files").tag(ExistingFilePolicy.rename)
                        Text("Skip download").tag(ExistingFilePolicy.skip)
                        Text("Replace existing file").tag(ExistingFilePolicy.replace)
                    }
                    .labelsHidden()
                    .menuStyle(.borderlessButton)
                    .frame(width: 170)
                }
            }
            typeFoldersCard
            settingsCard("Browser Takeover", symbol: "safari") {
                VStack(alignment: .leading, spacing: 7) {
                    toggleRow("Confirm browser downloads", isOn: $model.confirmBrowserDownloads)
                    Text("Choose VeloDrop, your browser, or cancel in the download confirmation window.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 24)
                }
            }
        }
    }

    private var network: some View {
        VStack(spacing: 12) {
            settingsCard("Speed Limit", symbol: "speedometer") {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 10) {
                        Text("Total download speed")
                            .font(.system(size: 12.5))
                        Spacer()
                        Picker("Total download speed", selection: $model.bandwidthLimit) {
                            Text("Unlimited").tag(Int64(0))
                            Text("1 MB/s").tag(Int64(1_000_000))
                            Text("5 MB/s").tag(Int64(5_000_000))
                            Text("10 MB/s").tag(Int64(10_000_000))
                        }
                        .labelsHidden()
                        .menuStyle(.borderlessButton)
                        .frame(width: 130)
                    }
                    Text("Per-download limits and connections can be changed in Download Progress.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            settingsCard("Quick Speed Limit", symbol: "tortoise") {
                VStack(alignment: .leading, spacing: 7) {
                    toggleRow("Limit speed now", isOn: $model.speedLimitMode)
                    HStack(spacing: 10) {
                        Text("Limited total speed")
                            .font(.system(size: 12.5))
                        Spacer()
                        Picker("Limited total speed", selection: $model.speedLimitModeRate) {
                            Text(verbatim: "256 KB/s").tag(Int64(256_000))
                            Text(verbatim: "512 KB/s").tag(Int64(512_000))
                            Text(verbatim: "1 MB/s").tag(Int64(1_000_000))
                            Text(verbatim: "2 MB/s").tag(Int64(2_000_000))
                            Text(verbatim: "5 MB/s").tag(Int64(5_000_000))
                        }
                        .labelsHidden()
                        .menuStyle(.borderlessButton)
                        .frame(width: 130)
                    }
                    Text("Use it during a video call or on a slow connection. Switch it with the tortoise in the status bar or the menu bar, or with ⇧⌘T.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            settingsCard("Proxy", symbol: "network") {
                Text("Browser downloads use the captured browser route. Other downloads use the macOS system proxy.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var browsers: some View {
        VStack(spacing: 12) {
            browserConnectors

            settingsCard("Browser Takeover", symbol: "hand.raised") {
                VStack(spacing: 0) {
                    toggleRow("Take over browser downloads", isOn: $model.browserTakeoverEnabled)
                    Text("Ordinary files that match these rules are offered in VeloDrop instead of in the browser.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 24)
                        .fixedSize(horizontal: false, vertical: true)

                    Divider().overlay(VD.hairline).padding(.leading, 24)

                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Minimum file size")
                                .font(.system(size: 12.5))
                            Text("Smaller files stay in the browser.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        TextField("", value: $model.browserMinimumMiB,
                                  format: .number.precision(.fractionLength(0...2)))
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 64)
                            .onChange(of: model.browserMinimumMiB) { _, value in
                                if value < 0 { model.browserMinimumMiB = 0 }
                                if value > 10_240 { model.browserMinimumMiB = 10_240 }
                            }
                        Text("MiB")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 7)

                    Divider().overlay(VD.hairline).padding(.leading, 24)

                    toggleRow("Reuse browser session headers", isOn: $model.browserReuseSessionHeaders)
                    Text("Only the accepted download may use its cookies and request headers. Redirects never receive them.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 24)
                        .fixedSize(horizontal: false, vertical: true)

                    Divider().overlay(VD.hairline).padding(.leading, 24)

                    toggleRow("Take over files of unknown size", isOn: $model.takeUnknownSize)
                    Text("Some servers don’t report a size until the download starts.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 24)
                        .fixedSize(horizontal: false, vertical: true)

                    Divider().overlay(VD.hairline).padding(.leading, 24)

                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.isTakeoverPaused ? "Takeover is paused" : "Pause takeover")
                                .font(.system(size: 12.5))
                            if let until = model.takeoverPausedUntil, model.isTakeoverPaused {
                                Text("Downloads stay in the browser until \(until.formatted(date: .omitted, time: .shortened)).")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Also available from the menu bar and the extension.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if model.isTakeoverPaused {
                            Button("Resume") { model.pauseTakeover(minutes: 0) }
                                .buttonStyle(VDSecondaryButtonStyle(compact: true))
                        } else {
                            Menu("Pause") {
                                Button("30 Minutes") { model.pauseTakeover(minutes: 30) }
                                Button("2 Hours") { model.pauseTakeover(minutes: 120) }
                                Button("Until Tomorrow") { model.pauseTakeover(minutes: minutesUntilTomorrow) }
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }
                    }
                    .padding(.vertical, 7)
                }
            }

            settingsCard("File Types", symbol: "doc.badge.gearshape") {
                VStack(alignment: .leading, spacing: 10) {
                    fileTypeField("Always leave in the browser", placeholder: "torrent ics pdf",
                                  text: $model.skipFileTypes)
                    fileTypeField("Always offer to VeloDrop, at any size", placeholder: "dmg iso pkg zip",
                                  text: $model.alwaysFileTypes)
                    Text("Separate extensions with spaces or commas. File types take priority over the minimum size.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            settingsCard("Site Rules", symbol: "globe") {
                VStack(alignment: .leading, spacing: 8) {
                    if model.siteRules.isEmpty {
                        Text("No site rules yet. Add one below, use the extension on a site, or let VeloDrop suggest one.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 4)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(model.siteRules) { rule in
                                siteRuleRow(rule)
                                if rule.id != model.siteRules.last?.id {
                                    Divider().overlay(VD.hairline).padding(.leading, 30)
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .background(Color.primary.opacity(0.03),
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(VD.hairline, lineWidth: 0.8)
                        )
                    }
                    HStack(spacing: 8) {
                        TextField("example.com", text: $newSite)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .onSubmit(addSite)
                        Picker("Mode", selection: $newSiteMode) {
                            Text("Use the Browser").tag(SiteMode.browser)
                            Text("Always VeloDrop").tag(SiteMode.velodrop)
                        }
                        .labelsHidden()
                        .fixedSize()
                        Button("Add", action: addSite)
                            .buttonStyle(VDSecondaryButtonStyle(compact: true))
                            .disabled(SiteKey.host(from: newSite) == nil)
                    }
                    Text("A rule covers the site and its subdomains. It checks the download URL, the final URL, and the page that started it.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            settingsCard("Learning", symbol: "brain") {
                VStack(alignment: .leading, spacing: 7) {
                    toggleRow("Suggest leaving a site to the browser", isOn: $model.learnSitePreferences)
                    Text("After you send \(SiteMemory.declineThreshold) downloads from the same site back to the browser within a week, or VeloDrop fails there \(SiteMemory.failureThreshold) times, VeloDrop asks whether to stop taking over that site.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 24)
                        .fixedSize(horizontal: false, vertical: true)
                    let limits = model.siteMemory.connectionLimits
                    if !limits.isEmpty {
                        Divider().overlay(VD.hairline).padding(.leading, 24)
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Servers limited to one connection")
                                    .font(.system(size: 12.5))
                                Text(limits.keys.sorted().joined(separator: ", "))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .truncationMode(.tail)
                            }
                            Spacer()
                            Button("Reset", action: model.clearLearnedConnectionLimits)
                                .buttonStyle(VDSecondaryButtonStyle(compact: true))
                        }
                        .padding(.leading, 24)
                    }
                }
            }
        }
    }

    private var minutesUntilTomorrow: Int {
        let calendar = Calendar.current
        let tomorrow = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: Date()) ?? Date())
        return max(1, Int(tomorrow.timeIntervalSinceNow / 60))
    }

    private func fileTypeField(_ title: LocalizedStringKey, placeholder: String,
                               text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 12.5))
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
        }
    }

    private func siteRuleRow(_ rule: SiteRule) -> some View {
        HStack(spacing: 9) {
            Image(systemName: rule.mode == .browser ? "safari" : "arrow.down.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(rule.mode == .browser ? VD.orange : VD.accent)
                .frame(width: 20)
            Text(rule.host)
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
            if rule.source != .manual {
                Text("Learned")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(VD.purple)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(VD.purple.opacity(0.12), in: Capsule())
                    .help(rule.source == .declines ? "Added after you declined downloads from this site."
                                                   : "Added after VeloDrop failed on this site.")
            }
            Spacer()
            Picker("Mode", selection: Binding(
                get: { rule.mode },
                set: { model.setSiteRule(host: rule.host, mode: $0, source: rule.source) }
            )) {
                Text("Use the Browser").tag(SiteMode.browser)
                Text("Always VeloDrop").tag(SiteMode.velodrop)
            }
            .labelsHidden()
            .menuStyle(.borderlessButton)
            .fixedSize()
            Button {
                model.removeSiteRule(rule.host)
            } label: {
                Image(systemName: "minus.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.vdPlain)
            .help("Remove Rule")
        }
        .padding(.vertical, 6)
    }

    private func addSite() {
        guard SiteKey.host(from: newSite) != nil else { return }
        model.setSiteRule(host: newSite, mode: newSiteMode)
        newSite = ""
    }

    private var browserConnectors: some View {
        settingsCard("Browser Extensions", symbol: "puzzlepiece.extension") {
            VStack(spacing: 0) {
                let browsers = SupportedBrowser.supported.sorted { $0.isInstalled && !$1.isInstalled }
                ForEach(browsers) { browser in
                    if browser.id != browsers.first?.id {
                        Divider().overlay(VD.hairline).padding(.leading, 42)
                    }
                    browserRow(browser)
                }
                .id(browserSetupVersion)
            }
        }
    }

    private func browserRow(_ browser: SupportedBrowser) -> some View {
        let connection = connections[browser.id]
        let ready = connection?.extensionVersion == currentVersion
        let passed = verified[browser.id].flatMap { $0.extensionVersion == currentVersion ? $0.checkedAt : nil }
        let registered = browser.isRegistered
        let runningTest = model.testingBrowser == browser.id
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Group {
                    if let icon = browser.icon {
                        Image(nsImage: icon).resizable().aspectRatio(contentMode: .fit)
                    } else {
                        Image(systemName: "globe").foregroundStyle(.secondary)
                    }
                }
                .frame(width: 25, height: 25)
                .opacity(browser.isInstalled ? 1 : 0.42)
                VStack(alignment: .leading, spacing: 3) {
                    Text(browser.name)
                        .font(.system(size: 12, weight: .semibold))
                    if !browser.isInstalled {
                        Text("Not installed").foregroundStyle(.secondary)
                    } else if runningTest {
                        Label("Testing download…", systemImage: "arrow.down.circle").foregroundStyle(VD.accent)
                    } else if registered, ready, let passed {
                        Label("Test passed \(Format.when(passed))", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(VD.green)
                    } else if registered, ready, let connection {
                        Label("Last connected \(Format.when(connection.checkedAt))", systemImage: "link")
                            .foregroundStyle(VD.green)
                    } else if registered, let version = connection?.extensionVersion {
                        Text("Extension \(version) needs updating").foregroundStyle(VD.orange)
                    } else {
                        Text(registered ? "Waiting for extension" : "Connector not set up").foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 11.5))
                Spacer(minLength: 8)
                if browser.isInstalled {
                    if registered, ready {
                        if runningTest {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Test Download") { model.testBrowser(browser) }
                                .buttonStyle(VDSecondaryButtonStyle(compact: true))
                                .disabled(model.testingBrowser != nil)
                        }
                    } else {
                        Button(registered ? "Extension Setup…" : "Connect…") { setupBrowser = browser }
                            .buttonStyle(VDPrimaryButtonStyle(compact: true))
                    }
                    if registered {
                        Menu {
                            if ready { Button("Extension Setup…") { setupBrowser = browser } }
                            Button("Disconnect…") { disconnectConfirmation = browser }
                                .disabled(runningTest)
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .accessibilityLabel("More actions for \(browser.name)")
                    }
                }
            }
            if let error = model.browserTestErrors[browser.id], registered {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.system(size: 11.5))
                    .foregroundStyle(VD.orange)
                    .padding(.leading, 35)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 9)
    }

    private func browserSetup(_ browser: SupportedBrowser) -> some View {
        let signed = browser.family == .firefox ? signedFirefoxExtension : nil
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                if let icon = browser.icon {
                    Image(nsImage: icon).resizable().aspectRatio(contentMode: .fit)
                        .frame(width: 36, height: 36)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Connect \(browser.name)").font(.title3.weight(.semibold))
                    Text(setupSubtitle(browser, signed: signed != nil))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if signed == nil {
                Text(browser.family == .firefox
                    ? "Choose Load Temporary Add-on and paste the manifest path with ⇧⌘G. The extension is removed when Firefox quits."
                    : "Turn on Developer mode, choose Load unpacked, then press ⇧⌘G to paste the extension folder. If VeloDrop is already listed, choose Reload instead.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .vdCard(padding: 12)
            }
            if let setupError {
                Label(setupError, systemImage: "exclamationmark.circle")
                    .foregroundStyle(VD.orange).font(.caption)
            }
            Divider()
            HStack {
                Button("Close") { setupBrowser = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(signed == nil ? "Copy Path and Open Browser" : "Open Signed Extension") {
                    install(browser, signed: signed)
                }
                .buttonStyle(VDPrimaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 470)
        .onAppear { setupError = nil }
    }

    private func setupSubtitle(_ browser: SupportedBrowser, signed: Bool) -> LocalizedStringKey {
        if signed { return "Open the signed extension in Firefox and confirm installation." }
        if browser.family == .firefox { return "Load the VeloDrop manifest from This Firefox." }
        return "Load or refresh VeloDrop in your browser’s extension manager."
    }

    private func install(_ browser: SupportedBrowser, signed: URL?) {
        do {
            guard try BrowserConnector.register(browser, bundle: Bundle.main.bundleURL) else { return }
            browserSetupVersion += 1
            setupBrowser = nil
            if let signed {
                browser.open(signed)
            } else {
                let clipboard = NSPasteboard.general
                clipboard.clearContents()
                clipboard.setString(browser.extensionSelectionPath(in: Bundle.main.bundleURL), forType: .string)
                browser.openInstallPage()
            }
        } catch {
            setupError = error.localizedDescription
        }
    }

    private func disconnect(_ browser: SupportedBrowser) {
        do {
            try BrowserConnector.remove(browser)
            model.workspace.removeBrowserConnection(browser.id)
            browserSetupVersion += 1
            refreshConnections()
        } catch {
            message = error.localizedDescription
            self.error = true
        }
    }

    // MARK: Appearance

    private var appearanceSection: some View {
        VStack(spacing: 12) {
            settingsCard("Appearance", symbol: "circle.lefthalf.filled") {
                HStack(spacing: 16) {
                    ForEach(AppearanceMode.allCases) { mode in
                        AppearanceTile(mode: mode, selected: theme.appearance == mode) {
                            theme.setAppearance(mode)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2)
            }
            settingsCard("Accent Color", symbol: "paintpalette") {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 6) {
                        ForEach(AccentTheme.allCases) { accent in
                            AccentSwatch(accent: accent, selected: theme.accent == accent) {
                                withAnimation(.easeInOut(duration: 0.2)) { theme.accent = accent }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    Text(theme.accent.title)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Divider().overlay(VD.hairline)
                    toggleRow("Softer colors", isOn: $theme.soft)
                    Text("Lowers saturation and removes gradients and glows, which is easier on the eyes over long sessions.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 24)
                        .fixedSize(horizontal: false, vertical: true)
                    ThemePreview()
                        .padding(.top, 4)
                }
            }
            settingsCard("Download List", symbol: "list.bullet.rectangle") {
                VStack(alignment: .leading, spacing: 0) {
                    if let library {
                        HStack(spacing: 8) {
                            Text("Text size")
                                .font(.system(size: 12.5))
                            Spacer()
                            Button {
                                library.setZoom(ZoomLevel.smaller(than: library.zoom))
                            } label: {
                                Image(systemName: "textformat.size.smaller")
                                    .frame(width: 26, height: 22)
                            }
                            .disabled(library.zoom <= ZoomLevel.range.lowerBound)
                            .help("Zoom Out (⌘-)")
                            Text(verbatim: "\(Int((library.zoom * 100).rounded()))%")
                                .font(.system(size: 12, weight: .medium))
                                .monospacedDigit()
                                .frame(width: 44)
                            Button {
                                library.setZoom(ZoomLevel.larger(than: library.zoom))
                            } label: {
                                Image(systemName: "textformat.size.larger")
                                    .frame(width: 26, height: 22)
                            }
                            .disabled(library.zoom >= ZoomLevel.range.upperBound)
                            .help("Zoom In (⌘+)")
                            Button("Actual Size") { library.setZoom(1) }
                                .disabled(abs(library.zoom - 1) < 0.001)
                        }
                        .buttonStyle(VDSecondaryButtonStyle(compact: true))
                        .padding(.vertical, 4)
                        Text("In the downloads window you can also hold ⌘ and scroll, or pinch on a trackpad.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(.bottom, 6)
                        Divider().overlay(VD.hairline)
                    }
                    toggleRow("Show previews of finished images, videos, and documents", isOn: $showThumbnails)
                }
            }
            settingsCard("Dock and Menu Bar", symbol: "dock.rectangle") {
                VStack(alignment: .leading, spacing: 0) {
                    toggleRow("Show download progress on the Dock icon", isOn: $dockProgress)
                    Divider().overlay(VD.hairline).padding(.leading, 24)
                    toggleRow("Show the number of active downloads on the Dock icon", isOn: $dockBadge)
                    Divider().overlay(VD.hairline).padding(.leading, 24)
                    toggleRow("Show VeloDrop in the menu bar", isOn: $showMenuBarIcon)
                }
            }
            settingsCard("Mouse and Trackpad", symbol: "computermouse") {
                VStack(alignment: .leading, spacing: 0) {
                    toggleRow("Zoom the list with ⌘ and the scroll wheel, or a pinch", isOn: $scrollToZoom)
                    Divider().overlay(VD.hairline).padding(.leading, 24)
                    toggleRow("Swipe a download sideways with two fingers", isOn: $swipeActions)
                    Text("Swipe right to pause, resume, or show the file. Swipe left to remove a finished download from the list.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 24)
                        .padding(.bottom, 6)
                        .fixedSize(horizontal: false, vertical: true)
                    Divider().overlay(VD.hairline).padding(.leading, 24)
                    HStack(spacing: 10) {
                        Text("Double-clicking a finished download")
                            .font(.system(size: 12.5))
                        Spacer()
                        Picker("Double-clicking a finished download", selection: $doubleClickAction) {
                            ForEach(DoubleClickAction.allCases) { action in
                                Text(action.title).tag(action.rawValue)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    .padding(.vertical, 6)
                    Divider().overlay(VD.hairline).padding(.leading, 24)
                    VStack(alignment: .leading, spacing: 4) {
                        gestureHint("Space or a force click", "Quick Look")
                        gestureHint("Return or ⌘↓", "Open the file")
                        gestureHint("Drag a finished download", "Copy the file to Finder or another app")
                        gestureHint("⌘V in the list", "Download the links on the clipboard")
                        gestureHint("⌘+  ⌘-  ⌘0", "Zoom in, zoom out, actual size")
                    }
                    .padding(.leading, 24)
                    .padding(.top, 8)
                }
            }
        }
    }

    private func gestureHint(_ gesture: LocalizedStringKey, _ result: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(gesture)
                .font(.system(size: 11, weight: .medium))
                .frame(width: 190, alignment: .leading)
            Text(result)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private var typeFoldersCard: some View {
        settingsCard("Folders by File Type", symbol: "folder.badge.gearshape") {
            VStack(alignment: .leading, spacing: 0) {
                Text("New downloads of these kinds go to their own folder. The rest use the default folder.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 6)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(FileCategory.allCases, id: \.self) { category in
                    if category != FileCategory.allCases.first { Divider().overlay(VD.hairline).padding(.leading, 24) }
                    HStack(spacing: 8) {
                        Image(systemName: category.symbol)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 16)
                        Text(category.title)
                            .font(.system(size: 12.5))
                        Spacer()
                        typeFolderMenu(category)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .fileImporter(isPresented: Binding(
            get: { choosingTypeFolder != nil },
            set: { if !$0 { choosingTypeFolder = nil } }
        ), allowedContentTypes: [.folder]) { result in
            if let category = choosingTypeFolder, let url = try? result.get() {
                model.typeFolders[category] = url.path
            }
            choosingTypeFolder = nil
        }
    }

    private func typeFolderMenu(_ category: FileCategory) -> some View {
        let current = model.typeFolders[category]
        return Menu {
            Button {
                model.typeFolders[category] = nil
            } label: {
                if current == nil { Label("Default Folder", systemImage: "checkmark") } else { Text("Default Folder") }
            }
            if let suggested = category.suggestedFolder {
                Button {
                    model.typeFolders[category] = suggested.path
                } label: {
                    let name = FileManager.default.displayName(atPath: suggested.path)
                    if current == suggested.path { Label(name, systemImage: "checkmark") } else { Text(name) }
                }
            }
            if let current, current != category.suggestedFolder?.path {
                Button {} label: { Label(FileManager.default.displayName(atPath: current), systemImage: "checkmark") }
                    .disabled(true)
            }
            Divider()
            Button("Choose Folder…") { choosingTypeFolder = category }
        } label: {
            HStack(spacing: 5) {
                if let current {
                    Image(nsImage: FolderMenu.icon(current))
                    Text(FileManager.default.displayName(atPath: current))
                } else {
                    Text("Default Folder")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 12))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(current ?? model.defaultFolder)
    }

    private func settingsCard<Content: View>(_ title: LocalizedStringKey, symbol: String,
                                             @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(VD.accent)
                SectionEyebrow(text: title)
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .vdCard(padding: 13)
    }

    private func toggleRow(_ title: LocalizedStringKey, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 8) {
            Toggle(title, isOn: isOn)
                .toggleStyle(.checkbox)
                .font(.system(size: 12.5))
            Spacer()
        }
        .padding(.vertical, 4)
    }

    private func refreshConnections() {
        connections = Dictionary(uniqueKeysWithValues: BrowserID.allCases.compactMap { id in
            model.workspace.browserConnection(id).map { (id, $0) }
        })
        verified = Dictionary(uniqueKeysWithValues: BrowserID.allCases.compactMap { id in
            model.workspace.browserTestResult(id).map { (id, $0) }
        })
    }

    private func checkForUpdates() {
        guard !checkingUpdate else { return }
        checkingUpdate = true
        updateMessage = String(localized: "Checking for updates…")
        Task {
            do {
                let release = try await UpdateChecker.latest()
                checkingUpdate = false
                updateMessage = nil
                guard UpdateChecker.isNewer(release.version, than: currentVersion) else {
                    let alert = NSAlert()
                    alert.messageText = String(localized: "You’re up to date")
                    alert.informativeText = String(localized: "VeloDrop \(currentVersion) is the newest version.")
                    alert.addButton(withTitle: String(localized: "OK"))
                    alert.runModal()
                    return
                }

                let alert = NSAlert()
                alert.messageText = String(localized: "VeloDrop \(release.version) is available")
                alert.informativeText = String(localized: "VeloDrop will quit, replace the old version, and reopen automatically.")
                alert.addButton(withTitle: String(localized: "Download and Install"))
                alert.addButton(withTitle: String(localized: "Release Notes"))
                alert.addButton(withTitle: String(localized: "Later"))
                switch alert.runModal() {
                case .alertFirstButtonReturn:
                    checkingUpdate = true
                    updateMessage = String(localized: "Downloading VeloDrop \(release.version)…")
                    try await UpdateInstaller.downloadAndOpen(release)
                    updateMessage = String(localized: "Opening the installer…")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { NSApp.terminate(nil) }
                case .alertSecondButtonReturn:
                    NSWorkspace.shared.open(release.pageURL)
                default:
                    break
                }
            } catch {
                checkingUpdate = false
                updateMessage = error.localizedDescription
            }
        }
    }

}

extension FileCategory {
    var title: LocalizedStringKey {
        switch self {
        case .video: "Video"
        case .audio: "Audio"
        case .image: "Images"
        case .document: "Documents"
        case .archive: "Archives and Disk Images"
        }
    }

    var symbol: String {
        switch self {
        case .video: "film"
        case .audio: "music.note"
        case .image: "photo"
        case .document: "doc.text"
        case .archive: "archivebox"
        }
    }

    /// The macOS folder meant for this kind of file, if there is one.
    var suggestedFolder: URL? {
        let directory: FileManager.SearchPathDirectory
        switch self {
        case .video: directory = .moviesDirectory
        case .audio: directory = .musicDirectory
        case .image: directory = .picturesDirectory
        case .document: directory = .documentDirectory
        case .archive: return nil
        }
        return FileManager.default.urls(for: directory, in: .userDomainMask).first
    }
}

// MARK: - Appearance controls

/// A small picture of a window in light, dark, or both, like System Settings.
private struct AppearanceTile: View {
    let mode: AppearanceMode
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                preview
                    .frame(width: 86, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(selected ? VD.accent : Color.primary.opacity(0.14), lineWidth: selected ? 2.5 : 0.8)
                    )
                Text(mode.title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
            }
        }
        .buttonStyle(.vdPlain)
        .accessibilityLabel(Text(mode.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var preview: some View {
        switch mode {
        case .light: MiniWindow(dark: false)
        case .dark: MiniWindow(dark: true)
        case .system:
            MiniWindow(dark: false)
                .overlay { MiniWindow(dark: true).mask { HStack(spacing: 0) { Color.clear; Color.black } } }
        }
    }
}

private struct MiniWindow: View {
    let dark: Bool

    var body: some View {
        let line = dark ? Color.white.opacity(0.22) : Color.black.opacity(0.12)
        ZStack(alignment: .topLeading) {
            dark ? Color(white: 0.16) : Color(white: 0.97)
            HStack(spacing: 0) {
                (dark ? Color(white: 0.21) : Color(white: 0.91)).frame(width: 22)
                Spacer()
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 2.5) {
                    Circle().fill(Color(red: 1, green: 0.37, blue: 0.34)).frame(width: 4.5, height: 4.5)
                    Circle().fill(Color(red: 1, green: 0.74, blue: 0.18)).frame(width: 4.5, height: 4.5)
                    Circle().fill(Color(red: 0.16, green: 0.79, blue: 0.25)).frame(width: 4.5, height: 4.5)
                }
                .padding(.bottom, 2)
                RoundedRectangle(cornerRadius: 2).fill(VD.accent).frame(width: 30, height: 6).padding(.leading, 26)
                RoundedRectangle(cornerRadius: 2).fill(line).frame(width: 46, height: 5).padding(.leading, 26)
                RoundedRectangle(cornerRadius: 2).fill(line).frame(width: 36, height: 5).padding(.leading, 26)
            }
            .padding(6)
        }
    }
}

/// One accent color, drawn like the swatches in System Settings.
private struct AccentSwatch: View {
    let accent: AccentTheme
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if accent == .system {
                    Circle().fill(AngularGradient(
                        colors: [.red, .orange, .yellow, .green, .teal, .blue, .purple, .pink, .red],
                        center: .center))
                } else {
                    Circle().fill(accent.swatch)
                }
                if selected {
                    Circle().fill(.white).frame(width: 7, height: 7)
                        .shadow(color: .black.opacity(0.25), radius: 1)
                }
            }
            .frame(width: 22, height: 22)
            .overlay(Circle().strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5))
            .padding(3)
            .overlay(Circle().strokeBorder(selected ? accent.swatch.opacity(0.5) : .clear, lineWidth: 2))
        }
        .buttonStyle(.vdPlain)
        .help(Text(accent.title))
        .accessibilityLabel(Text(accent.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A sample row and button in the current colors.
private struct ThemePreview: View {
    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(VD.accent.opacity(0.13))
                .frame(width: 30, height: 30)
                .overlay(
                    Image(systemName: "arrow.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(VD.accent)
                )
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: "VeloDrop-Sample.dmg")
                    .font(.system(size: 12, weight: .medium))
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(VD.accentGradient).frame(width: 124)
                }
                .frame(width: 190, height: 5)
            }
            Spacer()
            Button {} label: { Label("New Download", systemImage: "plus") }
                .buttonStyle(VDPrimaryButtonStyle(compact: true))
                .allowsHitTesting(false)
        }
        .padding(10)
        .background(VD.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityHidden(true)
    }
}
