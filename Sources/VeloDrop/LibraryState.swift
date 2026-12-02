import AppKit
import SwiftUI
import VeloCore

// MARK: - List options

enum DownloadScope: String, CaseIterable, Identifiable {
    case all, active, waiting, paused, completed, attention
    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .all: "All Downloads"
        case .active: "In progress"
        case .waiting: "Waiting"
        case .paused: "Paused"
        case .completed: "Finished"
        case .attention: "Needs Attention"
        }
    }

    var symbol: String {
        switch self {
        case .all: "tray.full"
        case .active: "arrow.down.circle"
        case .waiting: "clock"
        case .paused: "pause.circle"
        case .completed: "checkmark.circle"
        case .attention: "exclamationmark.circle"
        }
    }

    var tint: Color {
        switch self {
        case .all: VD.accent
        case .active: VD.accent
        case .waiting: VD.purple
        case .paused: VD.orange
        case .completed: VD.green
        case .attention: VD.red
        }
    }

    func includes(_ item: Transfer) -> Bool {
        switch self {
        case .all: true
        case .active: item.state == .downloading
        case .waiting: item.state == .queued || item.state == .awaitingConfirmation || item.isScheduled
        case .paused: item.state == .paused && !item.isScheduled
        case .completed: item.state.terminal && item.state != .failed
        case .attention: item.state == .failed
        }
    }
}

enum SortField: String, CaseIterable, Identifiable {
    case date, name, status, size, speed
    var id: Self { self }
    var title: LocalizedStringKey {
        switch self {
        case .date: "Newest"
        case .name: "Name"
        case .status: "Status"
        case .size: "Size"
        case .speed: "Speed"
        }
    }
}

enum FileKindFilter: String, CaseIterable, Identifiable {
    case all, video, audio, image, document, archive
    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .all: "All Types"
        case .video: "Video"
        case .audio: "Audio"
        case .image: "Images"
        case .document: "Documents"
        case .archive: "Archives"
        }
    }

    var category: FileCategory? {
        switch self {
        case .all: nil
        case .video: .video
        case .audio: .audio
        case .image: .image
        case .document: .document
        case .archive: .archive
        }
    }

    func includes(_ item: Transfer) -> Bool {
        guard let category else { return true }
        return FileCategory(fileName: item.displayName) == category
    }
}

struct AddRequest: Identifiable {
    let id = UUID()
    var text: String
}

struct DeletionRequest: Identifiable {
    let id = UUID()
    let ids: Set<UUID>
}

struct ScheduleRequest: Identifiable {
    let id = UUID()
    let ids: [UUID]
}

/// A row being swiped sideways with two fingers on a trackpad.
struct SwipeState: Equatable {
    let id: UUID
    var offset: CGFloat
}

// MARK: - Zoom

private struct LibraryZoomKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    /// The zoom of the download list, changed with ⌘ and the scroll wheel,
    /// a pinch on the trackpad, or View > Zoom In.
    var libraryZoom: CGFloat {
        get { self[LibraryZoomKey.self] }
        set { self[LibraryZoomKey.self] = newValue }
    }
}

extension View {
    /// A system font scaled by the list zoom.
    func zoomFont(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> some View {
        modifier(ZoomFont(size: size, weight: weight, design: design))
    }
}

private struct ZoomFont: ViewModifier {
    @Environment(\.libraryZoom) private var zoom
    let size: CGFloat
    let weight: Font.Weight
    let design: Font.Design

    func body(content: Content) -> some View {
        content.font(.system(size: size * zoom, weight: weight, design: design))
    }
}

/// What double-clicking a finished download does.
enum DoubleClickAction: String, CaseIterable, Identifiable {
    case open, reveal, quickLook
    var id: Self { self }

    static var current: DoubleClickAction {
        DoubleClickAction(rawValue: UserDefaults.standard.string(forKey: "doubleClickAction") ?? "") ?? .open
    }

    var title: LocalizedStringKey {
        switch self {
        case .open: "Open the File"
        case .reveal: "Show in Finder"
        case .quickLook: "Quick Look"
        }
    }
}

// MARK: - Window state

/// State of the downloads window that menu commands and gestures also change.
@MainActor @Observable
final class LibraryState {
    var search = ""
    var scope: DownloadScope = .all
    var fileKind: FileKindFilter = .all
    var sidebar: Bool { didSet { UserDefaults.standard.set(sidebar, forKey: "librarySidebar") } }
    var inspector: Bool { didSet { UserDefaults.standard.set(inspector, forKey: "libraryInspector") } }
    var sort: SortField { didSet { UserDefaults.standard.set(sort.rawValue, forKey: "librarySort") } }
    var ascending: Bool { didSet { UserDefaults.standard.set(ascending, forKey: "librarySortAscending") } }
    private(set) var zoom: Double { didSet { UserDefaults.standard.set(zoom, forKey: "libraryZoom") } }
    /// Shows the zoom percentage briefly after it changes, as browsers do.
    private(set) var zoomBadge = false
    var quickLookURL: URL?
    var quickLookItems: [URL] = []
    /// Bumped to move keyboard focus from the toolbar's search field to the list.
    var focusList = 0
    var add: AddRequest?
    var deletion: DeletionRequest?
    var scheduling: ScheduleRequest?
    var compactInspector = false
    var swipe: SwipeState?

    // Written on every hover or drag; nothing draws from them, so they are not observed.
    @ObservationIgnored var hoveredID: UUID?
    @ObservationIgnored var draggingID: UUID?
    @ObservationIgnored var visibleIDs: [UUID] = []
    @ObservationIgnored var canDockInspector = true
    @ObservationIgnored private var badgeTask: Task<Void, Never>?

    /// Window widths at which the side panes fit beside the list.
    static let inspectorWidth: CGFloat = 940
    static let sidebarWidth: CGFloat = 980
    static let bothPanesWidth: CGFloat = 1240

    init() {
        let defaults = UserDefaults.standard
        sidebar = defaults.object(forKey: "librarySidebar") as? Bool ?? true
        inspector = defaults.bool(forKey: "libraryInspector")
        sort = SortField(rawValue: defaults.string(forKey: "librarySort") ?? "") ?? .date
        ascending = defaults.bool(forKey: "librarySortAscending")
        zoom = ZoomLevel.clamp(defaults.object(forKey: "libraryZoom") as? Double ?? 1)
    }

    func setZoom(_ value: Double) {
        let clamped = ZoomLevel.clamp((value * 100).rounded() / 100)
        if clamped != zoom { zoom = clamped }
        zoomBadge = true
        badgeTask?.cancel()
        badgeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.1))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { self?.zoomBadge = false }
        }
    }

    func setScope(_ value: DownloadScope, model: DownloadModel) {
        guard scope != value else { return }
        scope = value
        model.selectedDownloads.removeAll()
    }
}

// MARK: - Menu state

/// What the menu bar commands can do right now. The app publishes a new value
/// only when something changes, so the menus stay current without rebuilding
/// every time a download makes progress.
struct MenuState: Equatable {
    var hasWindow = false
    var canOpen = false
    var canQuickLook = false
    var canReveal = false
    var canShowDetails = false
    var canPause = false
    var canResume = false
    var canStartNext = false
    var canSchedule = false
    var canStartNow = false
    var canPauseAll = false
    var canResumeAll = false
    var canCopyLink = false
    var canDownloadAgain = false
    var canOpenPage = false
    var canRemove = false
    var canTrash = false
    var canClear = false
    var speedLimitMode = false
    var takeoverPaused = false
    var sidebar = true
    var inspector = false
    var scope: DownloadScope = .all
    var zoom: Double = 1
}

final class MenuSignal: ObservableObject {
    @Published var state = MenuState()
}

// MARK: - Actions

/// Actions on downloads shared by the menu bar, context menus, keyboard
/// shortcuts, gestures, and buttons, so each does the same thing everywhere.
@MainActor
final class LibraryController {
    let model: DownloadModel
    let library: LibraryState
    var openProgress: (UUID) -> Void = { _ in }
    var showWindow: () -> Void = {}
    var focusSearchField: () -> Void = {}
    weak var window: NSWindow?

    init(model: DownloadModel, library: LibraryState) {
        self.model = model
        self.library = library
    }

    var undoManager: UndoManager? { window?.undoManager }
    private var windowVisible: Bool { window?.isVisible == true }

    /// The selected downloads, in list order.
    var selection: [Transfer] {
        let ids = model.selectedDownloads
        guard !ids.isEmpty else { return [] }
        let items = model.userTransfers.filter { ids.contains($0.id) }
        let order = Dictionary(uniqueKeysWithValues: library.visibleIDs.enumerated().map { ($0.element, $0.offset) })
        return items.sorted { (order[$0.id] ?? .max) < (order[$1.id] ?? .max) }
    }

    /// What a context menu acts on: the whole selection when the clicked row is
    /// part of it, otherwise only that row, as in Finder.
    func targets(for item: Transfer) -> [Transfer] {
        model.selectedDownloads.contains(item.id) ? selection : [item]
    }

    // MARK: Checks

    func canPause(_ items: [Transfer]) -> Bool { items.contains { $0.state.running } }
    func canResume(_ items: [Transfer]) -> Bool {
        items.contains { ($0.state == .paused || $0.state == .failed) && $0.url != nil }
    }
    func canReveal(_ items: [Transfer]) -> Bool {
        items.contains { $0.state == .completed && !model.isMissing($0) }
    }
    func canSchedule(_ items: [Transfer]) -> Bool {
        items.contains { $0.state.running || ($0.state == .paused && $0.url != nil) }
    }
    func canStartNext(_ items: [Transfer]) -> Bool { items.contains { $0.state == .queued } }
    func canTrash(_ items: [Transfer]) -> Bool { items.contains { model.deletableFileSize($0) != nil } }

    // MARK: Opening

    /// Double-click and Return: opens a finished file, or shows the progress
    /// of anything else.
    func open(_ items: [Transfer]) {
        for item in items.prefix(12) {
            switch item.state {
            case .awaitingConfirmation: model.askToConfirm(item)
            case .completed: model.openFile(item)
            default: openProgress(item.id)
            }
        }
    }

    /// Double-clicking a finished download does what Settings says; other
    /// downloads always open their progress window.
    func doubleClick(_ item: Transfer) {
        guard item.state == .completed, !model.isMissing(item) else { return open([item]) }
        switch DoubleClickAction.current {
        case .open: open([item])
        case .reveal: reveal([item])
        case .quickLook:
            model.selectedDownloads = [item.id]
            toggleQuickLook([item])
        }
    }

    func showDetails(_ items: [Transfer]) {
        for item in items.prefix(12) { openProgress(item.id) }
    }

    func reveal(_ items: [Transfer]) {
        model.reveal(items.filter { $0.state == .completed })
    }

    private func fileURL(_ item: Transfer) -> URL? {
        guard item.state == .completed, !model.isMissing(item), let path = item.finalPath,
              FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// Space and ⌘Y. With one download selected, the arrow keys in Quick Look
    /// move through every finished file in the list, as in Finder.
    func toggleQuickLook(_ items: [Transfer]? = nil) {
        if library.quickLookURL != nil {
            library.quickLookURL = nil
            return
        }
        let chosen = (items ?? selection).compactMap(fileURL)
        guard let first = chosen.first else {
            NSSound.beep()
            return
        }
        if chosen.count > 1 {
            library.quickLookItems = chosen
        } else {
            let byID = Dictionary(uniqueKeysWithValues: model.userTransfers.map { ($0.id, $0) })
            let all = library.visibleIDs.compactMap { byID[$0] }.compactMap(fileURL)
            library.quickLookItems = all.contains(first) ? all : [first]
        }
        library.quickLookURL = first
    }

    /// Keeps the list selection on the file Quick Look shows.
    func followQuickLook(_ url: URL?) {
        guard let url, let item = model.userTransfers.first(where: { $0.finalPath == url.path }) else { return }
        if model.selectedDownloads != [item.id] { model.selectedDownloads = [item.id] }
    }

    // MARK: Running

    func pause(_ items: [Transfer]) {
        for item in items where item.state.running { model.pause(item) }
    }

    func resume(_ items: [Transfer]) {
        for item in items where (item.state == .paused || item.state == .failed) && item.url != nil {
            model.resume(item)
        }
    }

    func pauseAll() { pause(model.userTransfers) }

    func resumeAll() {
        resume(model.userTransfers.filter { $0.state == .paused })
    }

    func startNext(_ items: [Transfer]) { model.startNext(items) }

    func schedule(_ items: [Transfer], at date: Date) {
        model.schedule(items, at: date)
    }

    func chooseStartTime(_ items: [Transfer]) {
        let ids = items.filter { $0.state.running || ($0.state == .paused && $0.url != nil) }.map(\.id)
        guard !ids.isEmpty else { return }
        library.scheduling = ScheduleRequest(ids: ids)
    }

    func setSpeedLimitMode(_ on: Bool) {
        model.speedLimitMode = on
        model.post(on ? String(localized: "Speed limit on: \(Format.rate(model.speedLimitModeRate)) in total.")
                      : String(localized: "Speed limit off."))
    }

    // MARK: Links

    func copyLinks(_ items: [Transfer]) { model.copyLinks(items) }

    func downloadAgain(_ items: [Transfer]) { model.downloadAgain(items) }

    func openPage(_ items: [Transfer]) {
        for item in items.prefix(5) { model.openDownloadPage(item) }
    }

    // MARK: Removing

    /// The Delete key. Finished downloads without a file of their own leave the
    /// list at once and can be put back with Undo. Anything else asks first.
    func delete(_ items: [Transfer]) {
        guard !items.isEmpty else { return }
        if items.allSatisfy({ $0.state.terminal }) && !canTrash(items) {
            model.removeFromList(items, undoManager: undoManager)
        } else {
            library.deletion = DeletionRequest(ids: Set(items.map(\.id)))
        }
    }

    /// Context menu "Remove from List": keeps the files.
    func removeFromList(_ items: [Transfer]) {
        guard !items.isEmpty else { return }
        if items.allSatisfy({ $0.state.terminal }) {
            model.removeFromList(items, undoManager: undoManager)
        } else {
            library.deletion = DeletionRequest(ids: Set(items.map(\.id)))
        }
    }

    /// ⌘⌫, as in Finder: moves finished files to the Trash at once. Undo puts
    /// them back. Unfinished downloads still ask first.
    func moveToTrash(_ items: [Transfer]) {
        guard !items.isEmpty else { return }
        if items.allSatisfy({ $0.state.terminal }) {
            model.moveToTrash(items, undoManager: undoManager)
        } else {
            library.deletion = DeletionRequest(ids: Set(items.map(\.id)))
        }
    }

    func clearFinished() { model.clearFinished(undoManager: undoManager) }

    // MARK: Window

    /// Opens New Download with the links on the clipboard already filled in.
    func newDownload(text: String? = nil) {
        showWindow()
        library.add = AddRequest(text: text ?? clipboardLinks())
    }

    /// ⌘V in the list: links on the clipboard go straight to New Download.
    func pasteLinks() {
        let links = clipboardLinks()
        guard !links.isEmpty else {
            NSSound.beep()
            return
        }
        newDownload(text: links)
    }

    func clipboardLinks() -> String {
        let board = NSPasteboard.general
        var text = board.string(forType: .string) ?? ""
        if let urls = board.readObjects(forClasses: [NSURL.self]) as? [URL] {
            text += "\n" + urls.map(\.absoluteString).joined(separator: "\n")
        }
        return LinkBatch.links(in: text).map(\.absoluteString).joined(separator: "\n")
    }

    func find() {
        showWindow()
        focusSearchField()
    }

    func setSearch(_ value: String) {
        guard library.search != value else { return }
        library.search = value
        model.selectedDownloads.removeAll()
    }

    /// Leaves the search field for the list, selecting the first result if asked.
    func focusList(selectFirst: Bool) {
        if selectFirst, model.selectedDownloads.isEmpty, let first = library.visibleIDs.first {
            model.selectedDownloads = [first]
        }
        library.focusList += 1
    }

    func show(_ scope: DownloadScope) {
        showWindow()
        library.setScope(scope, model: model)
    }

    /// Showing a pane in a narrow window widens the window to make room, as
    /// Finder and Xcode do, instead of quietly doing nothing.
    func toggleSidebar() {
        let showing = !library.sidebar
        if showing {
            let needed = library.inspector && library.canDockInspector ? LibraryState.bothPanesWidth : LibraryState.sidebarWidth
            widenWindow(to: needed)
        }
        withAnimation(.snappy(duration: 0.22)) { library.sidebar = showing }
    }

    func toggleInspector() {
        if library.inspector && library.canDockInspector {
            withAnimation(.snappy(duration: 0.22)) { library.inspector = false }
        } else if library.canDockInspector || widenWindow(to: LibraryState.inspectorWidth) {
            withAnimation(.snappy(duration: 0.22)) { library.inspector = true }
        } else {
            // The screen is too small for the panel beside the list.
            library.compactInspector.toggle()
        }
    }

    /// Returns false if the screen cannot fit the width.
    @discardableResult
    private func widenWindow(to width: CGFloat) -> Bool {
        guard let window, let screen = window.screen ?? NSScreen.main else { return false }
        let content = window.contentRect(forFrameRect: window.frame)
        guard content.width < width else { return true }
        let visible = screen.visibleFrame
        var frame = window.frame
        frame.size.width += width - content.width
        guard frame.width <= visible.width else { return false }
        if frame.maxX > visible.maxX { frame.origin.x = visible.maxX - frame.width }
        if frame.minX < visible.minX { frame.origin.x = visible.minX }
        window.setFrame(frame, display: true, animate: true)
        library.canDockInspector = true
        return true
    }

    func zoomIn() { library.setZoom(ZoomLevel.larger(than: library.zoom)) }
    func zoomOut() { library.setZoom(ZoomLevel.smaller(than: library.zoom)) }
    func resetZoom() { library.setZoom(1) }

    // MARK: Menu state

    func menuState() -> MenuState {
        let items = selection
        let all = model.userTransfers
        var state = MenuState()
        state.hasWindow = windowVisible
        state.canOpen = !items.isEmpty
        state.canQuickLook = items.contains { $0.state == .completed && !model.isMissing($0) }
        state.canReveal = canReveal(items)
        state.canShowDetails = !items.isEmpty
        state.canPause = canPause(items)
        state.canResume = canResume(items)
        state.canStartNext = canStartNext(items)
        state.canSchedule = canSchedule(items)
        state.canStartNow = items.contains(where: \.isScheduled)
        state.canPauseAll = all.contains { $0.state.running }
        state.canResumeAll = all.contains { $0.state == .paused && $0.url != nil }
        state.canCopyLink = items.contains { model.link(for: $0) != nil }
        state.canDownloadAgain = items.contains(where: model.canDownloadAgain)
        state.canOpenPage = items.contains { $0.referringPage != nil || model.link(for: $0) != nil }
        state.canRemove = !items.isEmpty
        state.canTrash = !items.isEmpty
        state.canClear = all.contains { $0.state.terminal }
        state.speedLimitMode = model.speedLimitMode
        state.takeoverPaused = model.isTakeoverPaused
        state.sidebar = library.sidebar
        state.inspector = library.inspector
        state.scope = library.scope
        state.zoom = library.zoom
        return state
    }
}
