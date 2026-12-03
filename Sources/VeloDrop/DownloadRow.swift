import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VeloCore

// MARK: - Column layout

/// Column widths of the download list. They grow with the list zoom.
struct ColumnMetrics {
    let zoom: CGFloat
    var spacing: CGFloat { 13 * zoom }
    var status: CGFloat { 100 * zoom }
    var size: CGFloat { 74 * zoom }
    var speed: CGFloat { 86 * zoom }
    var remaining: CGFloat { 70 * zoom }
    var actions: CGFloat { 72 * zoom }
}

// MARK: - Row

struct DownloadRow: View {
    let transfer: Transfer
    let controller: LibraryController
    let selected: Bool
    let showRates: Bool
    let queuePosition: Int?
    let select: (EventModifiers) -> Void
    @Environment(\.libraryZoom) private var zoom
    @Environment(\.queueReorderable) private var reorderable
    @State private var hovering = false

    private var model: DownloadModel { controller.model }
    private var library: LibraryState { controller.library }
    private var missing: Bool { model.isMissing(transfer) }
    private var showsProgress: Bool { transfer.state == .downloading || (transfer.state == .paused && !transfer.isScheduled) }
    private var metrics: ColumnMetrics { ColumnMetrics(zoom: zoom) }

    var body: some View {
        let offset = library.swipe?.id == transfer.id ? (library.swipe?.offset ?? 0) : 0
        rowContent
            .offset(x: offset)
            .background { swipeBackground(offset: offset) }
            .clipShape(RoundedRectangle(cornerRadius: 9 * zoom, style: .continuous))
            .contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                if inside { library.hoveredID = transfer.id }
                else if library.hoveredID == transfer.id { library.hoveredID = nil }
            }
            .gesture(selectionGesture)
            .contextMenu { DownloadContextMenu(transfer: transfer, controller: controller) }
            .modifier(RowDragging(transfer: transfer, controller: controller, missing: missing,
                                  reorderable: reorderable && queuePosition != nil))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(([transfer.displayName, statusText, detail]).filter { !$0.isEmpty }.joined(separator: ", ")))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityAction { select([]) }
            .accessibilityAction(named: Text("Open")) { controller.open([transfer]) }
    }

    private var rowContent: some View {
        HStack(spacing: metrics.spacing) {
            HStack(spacing: 10 * zoom) {
                FileIconTile(transfer: transfer, size: 34 * zoom, missing: missing)
                VStack(alignment: .leading, spacing: 3 * zoom) {
                    HStack(spacing: 5) {
                        Text(transfer.displayName)
                            .zoomFont(13, weight: .semibold)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(missing ? .secondary : .primary)
                        if (transfer.priority ?? 0) > 0 {
                            Image(systemName: "bolt.fill")
                                .zoomFont(8)
                                .foregroundStyle(VD.orange)
                                .help("High")
                        }
                    }
                    if !detail.isEmpty {
                        Text(detail)
                            .zoomFont(10.5)
                            .foregroundStyle(transfer.state == .failed ? VD.red.opacity(0.9) : .secondary)
                            .lineLimit(1)
                            .monospacedDigit()
                    }
                    if showsProgress {
                        VDProgressBar(fraction: transfer.fraction, tint: transfer.state.tint, height: 4 * zoom)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            status
                .frame(width: metrics.status, alignment: .leading)
            Text(max(transfer.total, transfer.received) > 0 ? Format.bytes(max(transfer.total, transfer.received)) : "—")
                .zoomFont(11)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: metrics.size, alignment: .trailing)
            if showRates {
                Text(transfer.state == .downloading ? Format.rate(transfer.speed) : "")
                    .zoomFont(11, weight: .semibold)
                    .monospacedDigit()
                    .foregroundStyle(VD.accent)
                    .frame(width: metrics.speed, alignment: .trailing)
                Text(transfer.state == .downloading ? transfer.remainingText : "")
                    .zoomFont(10.5)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: metrics.remaining, alignment: .trailing)
            }
            actions
                .frame(width: metrics.actions, alignment: .trailing)
        }
        .padding(.horizontal, 8 * zoom)
        .padding(.vertical, 6 * zoom)
        // Every row has the same height, so rows do not jump when a download
        // starts or finishes.
        .frame(minHeight: 48 * zoom)
        .background {
            RoundedRectangle(cornerRadius: 9 * zoom, style: .continuous)
                .fill(selected ? VD.accent.opacity(0.12)
                      : (hovering ? VD.rowHover : Color(nsColor: .textBackgroundColor)))
                .overlay(
                    RoundedRectangle(cornerRadius: 9 * zoom, style: .continuous)
                        .strokeBorder(selected ? VD.accent.opacity(0.32) : .clear, lineWidth: 1)
                )
        }
    }

    // MARK: Status

    private var statusText: String {
        if missing { return String(localized: "File Missing") }
        if transfer.isScheduled { return String(localized: "Scheduled") }
        return transfer.state.shortStatusText
    }

    /// Finished downloads are the quiet majority of the list. Their status is
    /// plain text, so downloads that need attention stand out.
    @ViewBuilder private var status: some View {
        if missing {
            Label("File Missing", systemImage: "questionmark.folder")
                .zoomFont(10.5, weight: .medium)
                .foregroundStyle(VD.orange)
                .lineLimit(1)
        } else if transfer.isScheduled {
            StatusBadge(state: .awaitingConfirmation, text: "Scheduled")
                .scaleEffect(zoom, anchor: .leading)
        } else if transfer.state == .completed || transfer.state == .canceled || transfer.state == .handedToBrowser {
            Text(transfer.state.shortStatusKey)
                .zoomFont(10.5)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else {
            StatusBadge(state: transfer.state, text: transfer.state.shortStatusKey)
                .scaleEffect(zoom, anchor: .leading)
        }
    }

    private var detail: String {
        switch transfer.state {
        case .awaitingConfirmation:
            return transfer.sourceBrowser?.name ?? String(localized: "From Browser")
        case .queued where transfer.waitingForNetwork == true:
            return Format.bytes(transfer.received)
        case .queued:
            guard let queuePosition else { return String(localized: "Waiting for a free slot") }
            return queuePosition == 0 ? String(localized: "Up next") : String(localized: "\(queuePosition + 1) in queue")
        case .paused where transfer.isScheduled:
            return transfer.startAt.map { String(localized: "Starts \(Format.startTime($0))") } ?? ""
        case .downloading, .paused:
            let percent = transfer.fraction.map { String(format: "%.0f%%", $0 * 100) }
            let connections = transfer.connections > 0
                ? String(localized: "\(transfer.connections) connections") : nil
            return [Format.bytes(transfer.received), percent, connections].compactMap { $0 }.joined(separator: " · ")
        case .completed:
            if missing { return String(localized: "Moved or deleted since it finished") }
            return [transfer.sourceURL?.host, Format.when(transfer.finishedAt ?? transfer.updatedAt)]
                .compactMap { $0 }.joined(separator: " · ")
        case .failed:
            return transfer.message ?? String(localized: "Download failed")
        case .canceled:
            return transfer.sourceURL?.host ?? ""
        case .handedToBrowser:
            return transfer.message ?? String(localized: "Sent back to the browser.")
        }
    }

    // MARK: Actions

    private var actions: some View {
        HStack(spacing: 1) {
            // Quiet rows show their buttons when the pointer is over them.
            let reveal = hovering || selected
            switch transfer.state {
            case .awaitingConfirmation:
                quickButton("checkmark", "Confirm…") { model.askToConfirm(transfer) }
            case .downloading, .queued:
                quickButton("pause.fill", "Pause") { model.pause(transfer) }
            case .paused where transfer.isScheduled:
                quickButton("play.fill", "Start Now") { model.resume(transfer) }
            case .paused:
                quickButton("play.fill", "Resume") { model.resume(transfer) }
            case .failed where transfer.url != nil:
                quickButton("arrow.clockwise", "Retry") { model.resume(transfer) }
            case .completed where missing:
                if model.canDownloadAgain(transfer) {
                    quickButton("arrow.down.circle", "Download Again") { model.downloadAgain([transfer]) }
                }
            case .completed where reveal:
                quickButton("eye", "Quick Look") { controller.toggleQuickLook([transfer]) }
                quickButton("folder", "Show in Finder") { model.reveal(transfer) }
            default:
                EmptyView()
            }
            Menu {
                DownloadContextMenu(transfer: transfer, controller: controller)
            } label: {
                Image(systemName: "ellipsis")
                    .zoomFont(11, weight: .medium)
                    .foregroundStyle(.secondary)
                    .frame(width: 22 * zoom, height: 22 * zoom)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .opacity(reveal || !transfer.state.terminal ? 1 : 0.45)
            .help("More actions")
            .accessibilityLabel("Actions for \(transfer.name)")
        }
    }

    private func quickButton(_ symbol: String, _ help: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .zoomFont(10, weight: .semibold)
                .foregroundStyle(.secondary)
                .frame(width: 22 * zoom, height: 22 * zoom)
                .background(hovering ? Color.primary.opacity(0.06) : .clear,
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.vdPlain)
        .help(help)
        .accessibilityLabel(Text(help))
    }

    // MARK: Swipe

    @ViewBuilder private func swipeBackground(offset: CGFloat) -> some View {
        if offset != 0 {
            let leading = offset > 0
            let action = leading ? LibraryEvents.leadingAction(transfer, missing: missing)
                                 : LibraryEvents.trailingAction(transfer)
            let armed = abs(offset) >= LibraryEvents.swipeThreshold
            ZStack(alignment: leading ? .leading : .trailing) {
                (action?.tint ?? Color.secondary).opacity(armed ? 0.95 : 0.55)
                if let action {
                    Label(action.title, systemImage: action.symbol)
                        .labelStyle(.titleAndIcon)
                        .zoomFont(11.5, weight: .semibold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .scaleEffect(armed ? 1.06 : 1)
                        .animation(.snappy(duration: 0.15), value: armed)
                }
            }
        }
    }

    private var selectionGesture: some Gesture {
        TapGesture().modifiers(.command).onEnded { select(.command) }
            .exclusively(before: TapGesture().modifiers(.shift).onEnded { select(.shift) })
            .exclusively(before: TapGesture(count: 2).onEnded { controller.doubleClick(transfer) })
            .exclusively(before: TapGesture().onEnded { select([]) })
    }
}

// MARK: - Dragging

/// Finished files drag out to Finder, Mail, or a chat. Waiting downloads drag
/// up and down to change the queue order.
private struct RowDragging: ViewModifier {
    let transfer: Transfer
    let controller: LibraryController
    let missing: Bool
    let reorderable: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if transfer.state == .completed, !missing, let path = transfer.finalPath {
            content.onDrag {
                NSItemProvider(contentsOf: URL(fileURLWithPath: path)) ?? NSItemProvider()
            }
        } else if reorderable {
            content
                .onDrag {
                    controller.library.draggingID = transfer.id
                    return NSItemProvider(object: transfer.id.uuidString as NSString)
                }
                .dropDestination(for: String.self) { _, _ in
                    controller.library.draggingID = nil
                    return true
                } isTargeted: { inside in
                    guard inside else { return }
                    reorder()
                }
        } else {
            content
        }
    }

    private func reorder() {
        guard let dragged = controller.library.draggingID, dragged != transfer.id else { return }
        let ids = controller.model.queue.map(\.id)
        guard let from = ids.firstIndex(of: dragged), let to = ids.firstIndex(of: transfer.id) else { return }
        // Moving down puts the download after the row under the pointer.
        let before: UUID? = from < to ? (to + 1 < ids.count ? ids[to + 1] : nil) : transfer.id
        withAnimation(.snappy(duration: 0.22)) {
            controller.model.moveInQueue(dragged, before: before)
        }
    }
}

// MARK: - Context menu

struct DownloadContextMenu: View {
    let transfer: Transfer
    let controller: LibraryController

    private var model: DownloadModel { controller.model }

    var body: some View {
        let items = controller.targets(for: transfer)
        let single = items.count == 1
        let finished = items.filter { $0.state == .completed && !model.isMissing($0) }

        if transfer.state == .awaitingConfirmation && single {
            Button("Confirm…") { model.askToConfirm(transfer) }
        }
        if !finished.isEmpty {
            Button("Open") { controller.open(controller.targets(for: transfer)) }
            if single, let path = transfer.finalPath {
                OpenWithMenu(transfer: transfer, file: URL(fileURLWithPath: path), model: model)
            }
            Button("Quick Look") { controller.toggleQuickLook(controller.targets(for: transfer)) }
            Button("Show in Finder") { controller.reveal(controller.targets(for: transfer)) }
        }
        Button("Download Details") { controller.showDetails(controller.targets(for: transfer)) }

        Divider()
        if controller.canPause(items) {
            Button("Pause") { controller.pause(controller.targets(for: transfer)) }
        }
        if items.contains(where: \.isScheduled) {
            Button("Start Now") { controller.resume(controller.targets(for: transfer)) }
        } else if controller.canResume(items) {
            Button(items.allSatisfy({ $0.state == .failed }) ? LocalizedStringKey("Retry") : LocalizedStringKey("Resume")) {
                controller.resume(controller.targets(for: transfer))
            }
        }
        if single, transfer.state == .failed, transfer.url != nil, model.effectiveConnections(transfer) > 1 {
            Button("Retry with One Connection") { model.retrySingleConnection(transfer) }
        }
        if controller.canStartNext(items) {
            Button("Start Next") { controller.startNext(controller.targets(for: transfer)) }
        }
        if controller.canSchedule(items) {
            Menu("Start Later") {
                Button("In 1 Hour") {
                    controller.schedule(controller.targets(for: transfer), at: Date().addingTimeInterval(60 * 60))
                }
                Button("Tonight at 1:00 AM") {
                    controller.schedule(controller.targets(for: transfer), at: ScheduleTime.next(hour: 1))
                }
                Button("Choose a Time…") { controller.chooseStartTime(controller.targets(for: transfer)) }
            }
        }

        Divider()
        if items.contains(where: { model.link(for: $0) != nil }) {
            Button(single ? LocalizedStringKey("Copy Link") : LocalizedStringKey("Copy Links")) { controller.copyLinks(controller.targets(for: transfer)) }
        }
        if items.contains(where: model.canDownloadAgain) {
            Button("Download Again") { controller.downloadAgain(controller.targets(for: transfer)) }
        }
        if single, transfer.referringPage != nil || (transfer.fromBrowser && transfer.sourceURL != nil) {
            Button("Open Download Page") { model.openDownloadPage(transfer) }
        }
        if single, transfer.state == .failed, !transfer.fromBrowser, model.link(for: transfer) != nil {
            Button("Download in Browser") { model.openLinkInBrowser(transfer) }
        }
        if single, transfer.fromBrowser, transfer.state.terminal, let site = model.siteKey(transfer),
           !model.siteRules.contains(where: { SiteKey.matches(host: site, rule: $0.host) }) {
            Button("Always Use the Browser for \(site)") { model.keepSiteInBrowser(transfer) }
        }
        if single, transfer.fromBrowser, !transfer.state.terminal {
            Button("Continue in Browser") { model.useBrowser(transfer) }
        }

        Divider()
        if items.contains(where: { !$0.state.terminal }) {
            Button(single ? LocalizedStringKey("Cancel Download") : LocalizedStringKey("Cancel Downloads"), role: .destructive) {
                for item in controller.targets(for: transfer) where !item.state.terminal { model.cancel(item) }
            }
        }
        if items.allSatisfy({ $0.state.terminal }) {
            Button("Remove from List") { controller.removeFromList(controller.targets(for: transfer)) }
        }
        if controller.canTrash(items) {
            Button("Move to Trash", role: .destructive) { controller.moveToTrash(controller.targets(for: transfer)) }
        } else if items.contains(where: { !$0.state.terminal }) {
            Button("Delete…", role: .destructive) { controller.delete(controller.targets(for: transfer)) }
        }
    }
}

/// "Open With", listing the apps that can open the file with the default first.
private struct OpenWithMenu: View {
    let transfer: Transfer
    let file: URL
    let model: DownloadModel

    var body: some View {
        let apps = OpenWithApps.apps(for: file)
        if !apps.isEmpty {
            Menu("Open With") {
                ForEach(apps, id: \.self) { app in
                    Button {
                        model.openFile(transfer, with: app)
                    } label: {
                        Label {
                            Text(FileManager.default.displayName(atPath: app.path))
                        } icon: {
                            Image(nsImage: OpenWithApps.icon(for: app))
                        }
                    }
                }
            }
        }
    }
}

/// Launch Services answers are kept per file type, because menus are built
/// for every visible row.
@MainActor
enum OpenWithApps {
    private static var cache: [String: [URL]] = [:]
    private static var icons: [URL: NSImage] = [:]

    static func apps(for file: URL) -> [URL] {
        let key = file.pathExtension.lowercased()
        if let cached = cache[key] { return cached }
        var apps = NSWorkspace.shared.urlsForApplications(toOpen: file)
        if let preferred = NSWorkspace.shared.urlForApplication(toOpen: file) {
            apps.removeAll { $0 == preferred }
            apps.insert(preferred, at: 0)
        }
        var seen = Set<String>()
        let unique = Array(apps.filter { seen.insert($0.lastPathComponent).inserted }.prefix(12))
        cache[key] = unique
        return unique
    }

    static func icon(for app: URL) -> NSImage {
        if let icon = icons[app] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: app.path)
        icon.size = NSSize(width: 16, height: 16)
        icons[app] = icon
        return icon
    }
}

// MARK: - Transfer text

extension Transfer {
    var statusText: String {
        switch state {
        case .awaitingConfirmation: String(localized: "Waiting for confirmation")
        case .queued: waitingForNetwork == true ? String(localized: "Waiting for network") : String(localized: "Waiting")
        case .downloading: fraction.map { String(format: "%.0f%%", $0 * 100) } ?? String(localized: "Downloading")
        case .paused: isScheduled ? String(localized: "Scheduled") : String(localized: "Paused")
        case .completed: String(localized: "Completed")
        case .failed: String(localized: "Download failed")
        case .canceled: String(localized: "Canceled")
        case .handedToBrowser: String(localized: "Sent back to the browser.")
        }
    }

    var remainingText: String {
        guard state == .downloading else { return "—" }
        guard speed > 0, total > received else { return String(localized: "Estimating…") }
        let seconds = (total - received) / speed
        return Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond))
    }
}
