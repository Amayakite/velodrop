import SwiftUI
import VeloCore

/// The menu bar. Every action has a menu item, so it can be found without
/// knowing the shortcut, and the shortcuts follow Finder, Safari, and
/// Transmission where they have one.
struct VeloDropCommands: Commands {
    let controller: LibraryController
    @ObservedObject var signal: MenuSignal
    let openPreferences: () -> Void
    let openUpdates: () -> Void
    let openDownloads: () -> Void

    var body: some Commands {
        let state = signal.state
        CommandGroup(replacing: .appSettings) {
            Button("Settings…", action: openPreferences).keyboardShortcut(",")
        }
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…", action: openUpdates)
        }
        CommandGroup(replacing: .help) {
            Button("VeloDrop User Guide") {
                let chinese = Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true
                let page = chinese ? "docs/GUIDE.zh-CN.md" : "README.en.md"
                if let url = URL(string: "https://github.com/Amayakite/velodrop/blob/main/\(page)") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        CommandGroup(replacing: .newItem) {
            Button("New Download…") { controller.newDownload() }
                .keyboardShortcut("n")
            Button("Find Downloads") { controller.find() }
                .keyboardShortcut("f")
        }

        CommandMenu("Downloads") {
            Button("Open") { controller.open(controller.selection) }
                .keyboardShortcut("o")
                .disabled(!state.hasWindow || !state.canOpen)
            Button("Quick Look") { controller.toggleQuickLook() }
                .keyboardShortcut("y")
                .disabled(!state.hasWindow || !state.canQuickLook)
            Button("Show in Finder") { controller.reveal(controller.selection) }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(!state.hasWindow || !state.canReveal)
            Button("Download Details") { controller.showDetails(controller.selection) }
                .keyboardShortcut("i")
                .disabled(!state.hasWindow || !state.canShowDetails)
            Divider()
            Button("Pause") { controller.pause(controller.selection) }
                .keyboardShortcut(".")
                .disabled(!state.hasWindow || !state.canPause)
            Button("Resume") { controller.resume(controller.selection) }
                .keyboardShortcut("/")
                .disabled(!state.hasWindow || !state.canResume)
            Button("Start Next") { controller.startNext(controller.selection) }
                .disabled(!state.hasWindow || !state.canStartNext)
            Menu("Start Later") {
                Button("In 1 Hour") {
                    controller.schedule(controller.selection, at: Date().addingTimeInterval(60 * 60))
                }
                Button("Tonight at 1:00 AM") {
                    controller.schedule(controller.selection, at: ScheduleTime.next(hour: 1))
                }
                Button("Choose a Time…") { controller.chooseStartTime(controller.selection) }
            }
            .disabled(!state.hasWindow || !state.canSchedule)
            Divider()
            Button("Pause All") { controller.pauseAll() }
                .keyboardShortcut(".", modifiers: [.command, .option])
                .disabled(!state.canPauseAll)
            Button("Resume All") { controller.resumeAll() }
                .keyboardShortcut("/", modifiers: [.command, .option])
                .disabled(!state.canResumeAll)
            Toggle("Limit Speed", isOn: Binding(
                get: { state.speedLimitMode },
                set: { controller.setSpeedLimitMode($0) }
            ))
            .keyboardShortcut("t", modifiers: [.command, .shift])
            Menu("Browser Takeover") {
                if state.takeoverPaused {
                    Button("Resume Browser Takeover") { controller.model.pauseTakeover(minutes: 0) }
                } else {
                    Button("Pause for 30 Minutes") { controller.model.pauseTakeover(minutes: 30) }
                    Button("Pause for 2 Hours") { controller.model.pauseTakeover(minutes: 120) }
                    Button("Pause Until Tomorrow") {
                        let minutes = Int(ScheduleTime.next(hour: 0).timeIntervalSinceNow / 60) + 1
                        controller.model.pauseTakeover(minutes: min(minutes, 24 * 60))
                    }
                }
            }
            Divider()
            Button("Copy Link") { controller.copyLinks(controller.selection) }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(!state.hasWindow || !state.canCopyLink)
            Button("Download Again") { controller.downloadAgain(controller.selection) }
                .disabled(!state.hasWindow || !state.canDownloadAgain)
            Button("Open Download Page") { controller.openPage(controller.selection) }
                .disabled(!state.hasWindow || !state.canOpenPage)
            Divider()
            Button("Remove from List") { controller.removeFromList(controller.selection) }
                .disabled(!state.hasWindow || !state.canRemove)
            Button("Move to Trash") { controller.moveToTrash(controller.selection) }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(!state.hasWindow || !state.canTrash)
            Button("Clear Finished Downloads") { controller.clearFinished() }
                .disabled(!state.canClear)
        }

        CommandGroup(after: .toolbar) {
            Button(state.sidebar ? LocalizedStringKey("Hide Sidebar") : LocalizedStringKey("Show Sidebar")) { controller.toggleSidebar() }
                .keyboardShortcut("s", modifiers: [.command, .control])
                .disabled(!state.hasWindow)
            Button(state.inspector ? LocalizedStringKey("Hide Details Panel") : LocalizedStringKey("Show Details Panel")) { controller.toggleInspector() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(!state.hasWindow)
            Divider()
            Button("Zoom In") { controller.zoomIn() }
                .keyboardShortcut("+")
                .disabled(!state.hasWindow || state.zoom >= ZoomLevel.range.upperBound)
            Button("Zoom Out") { controller.zoomOut() }
                .keyboardShortcut("-")
                .disabled(!state.hasWindow || state.zoom <= ZoomLevel.range.lowerBound)
            Button("Actual Size") { controller.resetZoom() }
                .keyboardShortcut("0")
                .disabled(!state.hasWindow || state.zoom == 1)
            Divider()
            ForEach(Array(DownloadScope.allCases.enumerated()), id: \.element) { index, scope in
                Button(scope.title) { controller.show(scope) }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
            }
        }

        CommandGroup(after: .windowArrangement) {
            Button("Downloads", action: openDownloads)
                .keyboardShortcut("l", modifiers: [.command, .option])
        }
    }
}
