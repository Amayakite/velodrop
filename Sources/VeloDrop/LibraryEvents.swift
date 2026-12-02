import AppKit
import SwiftUI
import VeloCore

/// Mouse and trackpad habits in the downloads window that SwiftUI does not
/// offer on its own:
///
/// - ⌘ + scroll wheel zooms the list, as in a browser. A trackpad pinch and a
///   two-finger double tap (smart zoom) do the same.
/// - Swiping a row sideways with two fingers pauses, resumes, or removes it,
///   as in Mail.
/// - A right-click or Control-click selects the row under the pointer first,
///   so the context menu acts on it, as in Finder.
/// - A force click shows the file in Quick Look, as in Finder.
@MainActor
final class LibraryEvents {
    private let controller: LibraryController
    private var monitors: [Any] = []

    private enum Swipe { case undecided, swiping, ignored }
    private var swipe: Swipe = .ignored
    private var swipeID: UUID?
    private var swipeOffset: CGFloat = 0
    private var swallowMomentum = false
    private var zoomAccumulator: CGFloat = 0

    /// How far a row must travel before letting go performs its action.
    static let swipeThreshold: CGFloat = 96

    init(controller: LibraryController) {
        self.controller = controller
    }

    private var library: LibraryState { controller.library }
    private var model: DownloadModel { controller.model }
    /// Settings > General > Mouse and Trackpad.
    private var zoomGestures: Bool { UserDefaults.standard.object(forKey: "scrollToZoom") as? Bool ?? true }
    private var swipeGestures: Bool { UserDefaults.standard.object(forKey: "swipeActions") as? Bool ?? true }

    func install() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.scrollWheel, .magnify, .smartMagnify, .rightMouseDown,
                                           .leftMouseDown, .pressure, .keyDown]
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            // Local monitors run on the main thread, inside the app's event loop.
            var result: NSEvent? = event
            MainActor.assumeIsolated { result = self?.handle(event) ?? event }
            return result
        }) {
            monitors.append(monitor)
        }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard let window = controller.window, event.window === window else { return event }
        switch event.type {
        case .scrollWheel: return scroll(event)
        case .magnify:
            guard zoomGestures else { return event }
            library.setZoom(library.zoom * (1 + Double(event.magnification)))
            return nil
        case .smartMagnify:
            guard zoomGestures else { return event }
            library.setZoom(abs(library.zoom - 1) < 0.01 ? 1.25 : 1)
            return nil
        case .rightMouseDown:
            selectHoveredRow()
            return event
        case .leftMouseDown:
            if event.modifierFlags.contains(.control) { selectHoveredRow() }
            return event
        case .pressure:
            // Stage 2 is the deeper click after the first one.
            if event.stage == 2, event.stageTransition > 0, let id = library.hoveredID,
               let item = model.userTransfers.first(where: { $0.id == id }), item.state == .completed {
                model.selectedDownloads = [id]
                if library.quickLookURL == nil { controller.toggleQuickLook([item]) }
            }
            return event
        case .keyDown:
            return key(event)
        default:
            return event
        }
    }

    // MARK: Keys

    /// ⌘= zooms in like ⌘+, which needs Shift on most keyboards.
    private func key(_ event: NSEvent) -> NSEvent? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags == .command, event.charactersIgnoringModifiers == "=" else { return event }
        controller.zoomIn()
        return nil
    }

    // MARK: Right-click

    private func selectHoveredRow() {
        guard let id = library.hoveredID, !model.selectedDownloads.contains(id) else { return }
        model.selectedDownloads = [id]
    }

    // MARK: Scrolling

    private func scroll(_ event: NSEvent) -> NSEvent? {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command), zoomGestures {
            zoom(with: event)
            return nil
        }
        guard event.hasPreciseScrollingDeltas, swipeGestures || swipe == .swiping else { return event }

        // Momentum that follows a swipe would otherwise scroll the list.
        if !event.momentumPhase.isEmpty {
            if event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) {
                let swallow = swallowMomentum
                swallowMomentum = false
                return swallow ? nil : event
            }
            return swallowMomentum ? nil : event
        }

        if event.phase.contains(.began) {
            swallowMomentum = false
            swipe = .undecided
            swipeID = library.hoveredID
            swipeOffset = 0
            return event
        }

        if event.phase.contains(.changed) {
            if swipe == .undecided {
                let dx = abs(event.scrollingDeltaX), dy = abs(event.scrollingDeltaY)
                guard dx + dy >= 1.5 else { return event }
                if let id = swipeID, dx > dy * 1.6, hasSwipeAction(id) {
                    swipe = .swiping
                } else {
                    swipe = .ignored
                }
            }
            guard swipe == .swiping, let id = swipeID else { return event }
            // With natural scrolling the delta follows the fingers.
            let fingers = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
            swipeOffset = resisted(swipeOffset + fingers, for: id)
            library.swipe = SwipeState(id: id, offset: swipeOffset)
            return nil
        }

        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            if swipe == .swiping, let id = swipeID {
                if event.phase.contains(.ended), abs(swipeOffset) >= Self.swipeThreshold {
                    perform(id, leading: swipeOffset > 0)
                }
                withAnimation(.snappy(duration: 0.25)) { library.swipe = nil }
                swallowMomentum = true
            }
            swipe = .ignored
            swipeID = nil
            swipeOffset = 0
            return event
        }
        return event
    }

    /// Mouse wheels zoom one step per notch; trackpads zoom smoothly.
    private func zoom(with event: NSEvent) {
        var delta = event.scrollingDeltaY
        if event.isDirectionInvertedFromDevice { delta = -delta }
        if event.hasPreciseScrollingDeltas {
            library.setZoom(library.zoom * (1 + Double(delta) * 0.006))
        } else {
            zoomAccumulator += delta
            guard abs(zoomAccumulator) >= 1 else { return }
            if zoomAccumulator > 0 { controller.zoomIn() } else { controller.zoomOut() }
            zoomAccumulator = 0
        }
    }

    // MARK: Swipe actions

    /// Swiping right (leading) pauses, resumes, retries, or shows the file.
    /// Swiping left (trailing) removes a finished download from the list.
    enum SwipeAction {
        case pause, resume, retry, reveal, remove

        var title: LocalizedStringKey {
            switch self {
            case .pause: "Pause"
            case .resume: "Resume"
            case .retry: "Retry"
            case .reveal: "Show in Finder"
            case .remove: "Remove"
            }
        }

        var symbol: String {
            switch self {
            case .pause: "pause.fill"
            case .resume: "play.fill"
            case .retry: "arrow.clockwise"
            case .reveal: "folder.fill"
            case .remove: "trash.fill"
            }
        }

        var tint: Color {
            switch self {
            case .pause: VD.orange
            case .resume, .retry: VD.accent
            case .reveal: VD.teal
            case .remove: VD.red
            }
        }
    }

    static func leadingAction(_ item: Transfer, missing: Bool) -> SwipeAction? {
        switch item.state {
        case .downloading, .queued: .pause
        case .paused where item.url != nil: .resume
        case .failed where item.url != nil: .retry
        case .completed where !missing: .reveal
        default: nil
        }
    }

    static func trailingAction(_ item: Transfer) -> SwipeAction? {
        item.state.terminal ? .remove : nil
    }

    private func item(_ id: UUID) -> Transfer? {
        model.userTransfers.first { $0.id == id }
    }

    private func hasSwipeAction(_ id: UUID) -> Bool {
        guard let item = item(id) else { return false }
        return Self.leadingAction(item, missing: model.isMissing(item)) != nil || Self.trailingAction(item) != nil
    }

    /// Follows the fingers in a direction with an action and resists in one without.
    private func resisted(_ offset: CGFloat, for id: UUID) -> CGFloat {
        guard let item = item(id) else { return 0 }
        let leading = Self.leadingAction(item, missing: model.isMissing(item)) != nil
        let trailing = Self.trailingAction(item) != nil
        if offset > 0 && !leading { return min(offset, 12) }
        if offset < 0 && !trailing { return max(offset, -12) }
        let limit: CGFloat = 180
        if abs(offset) <= limit { return offset }
        return (offset > 0 ? 1 : -1) * (limit + (abs(offset) - limit) * 0.25)
    }

    private func perform(_ id: UUID, leading: Bool) {
        guard let item = item(id) else { return }
        let action = leading ? Self.leadingAction(item, missing: model.isMissing(item)) : Self.trailingAction(item)
        switch action {
        case .pause: model.pause(item)
        case .resume, .retry: model.resume(item)
        case .reveal: model.reveal(item)
        case .remove: model.removeFromList([item], undoManager: controller.undoManager)
        case nil: break
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }

    func uninstall() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
    }
}
