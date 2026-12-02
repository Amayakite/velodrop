import AppKit
import SwiftUI
import VeloCore

// MARK: - Menu bar

enum StatusIcon {
    static func idle(active: Bool) -> NSImage? {
        NSImage(systemSymbolName: active ? "arrow.down.circle.fill" : "arrow.down.circle",
                accessibilityDescription: "VeloDrop")
    }

    /// A ring that fills with the overall progress, around a down arrow.
    static func progress(_ fraction: Double) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let ring = rect.insetBy(dx: 1.75, dy: 1.75)
            let center = NSPoint(x: ring.midX, y: ring.midY)
            NSColor.black.withAlphaComponent(0.28).setStroke()
            let track = NSBezierPath(ovalIn: ring)
            track.lineWidth = 2
            track.stroke()

            NSColor.black.setStroke()
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: ring.width / 2, startAngle: 90,
                          endAngle: 90 - 360 * CGFloat(min(max(fraction, 0.02), 1)), clockwise: true)
            arc.lineWidth = 2
            arc.lineCapStyle = .round
            arc.stroke()

            let arrow = NSBezierPath()
            arrow.move(to: NSPoint(x: center.x, y: center.y + 3.6))
            arrow.line(to: NSPoint(x: center.x, y: center.y - 3.4))
            arrow.move(to: NSPoint(x: center.x - 3, y: center.y - 0.4))
            arrow.line(to: NSPoint(x: center.x, y: center.y - 3.4))
            arrow.line(to: NSPoint(x: center.x + 3, y: center.y - 0.4))
            arrow.lineWidth = 1.6
            arrow.lineCapStyle = .round
            arrow.lineJoinStyle = .round
            arrow.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "VeloDrop"
        return image
    }
}

/// The app icon with a progress bar, shown in the Dock while downloads run.
final class DockProgressView: NSView {
    var progress: Double = 0 {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSApp.applicationIconImage?.draw(in: bounds)
        let bar = NSRect(x: bounds.width * 0.13, y: bounds.height * 0.09,
                         width: bounds.width * 0.74, height: max(bounds.height * 0.11, 8))
        NSColor.black.withAlphaComponent(0.62).setFill()
        NSBezierPath(roundedRect: bar, xRadius: bar.height / 2, yRadius: bar.height / 2).fill()
        let inner = bar.insetBy(dx: 2.5, dy: 2.5)
        var fill = inner
        fill.size.width = max(inner.height, inner.width * CGFloat(min(max(progress, 0), 1)))
        NSColor(calibratedRed: 0.376, green: 0.639, blue: 1, alpha: 1).setFill()
        NSBezierPath(roundedRect: fill, xRadius: fill.height / 2, yRadius: fill.height / 2).fill()
    }
}

struct MenuBarPanel: View {
    let model: DownloadModel
    let openDownloads: () -> Void
    let openPreferences: () -> Void
    let showProgress: (UUID) -> Void
    var newDownload: () -> Void = {}

    private var current: [Transfer] {
        model.userTransfers.filter { !$0.state.terminal }.sorted { $0.createdAt > $1.createdAt }
    }

    private var finished: [Transfer] {
        model.userTransfers.filter { $0.state == .completed }
            .sorted { ($0.finishedAt ?? $0.updatedAt) > ($1.finishedAt ?? $1.updatedAt) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(VD.hairline)
            VStack(alignment: .leading, spacing: 4) {
                if current.isEmpty && finished.isEmpty {
                    Text("No downloads yet")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 22)
                }
                if !current.isEmpty {
                    SectionEyebrow(text: "In progress").padding(.horizontal, 6).padding(.top, 4)
                    ForEach(current.prefix(5)) { item in row(item) }
                }
                if !finished.isEmpty {
                    SectionEyebrow(text: "Recently Finished").padding(.horizontal, 6).padding(.top, 6)
                    ForEach(finished.prefix(current.isEmpty ? 5 : 3)) { item in row(item) }
                }
            }
            .padding(8)
            Divider().overlay(VD.hairline)
            footer
        }
        .frame(width: 340)
    }

    private var header: some View {
        HStack(spacing: 10) {
            BrandMark(size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text("VeloDrop")
                    .font(.system(size: 13, weight: .semibold))
                Text(model.activeCount > 0 ? "\(model.activeCount) active" : "No active downloads")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer()
            if model.rate > 0 {
                Text(Format.compactRate(model.rate))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(VD.accent)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.default, value: model.rate)
            }
        }
        .padding(12)
    }

    private func row(_ item: Transfer) -> some View {
        HStack(spacing: 9) {
            FileIconTile(transfer: item, size: 30)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.displayName)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if item.state == .downloading || item.state == .paused || item.state == .queued {
                    VDProgressBar(fraction: item.fraction, tint: item.state.tint, height: 4)
                }
                Text(detail(item))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            switch item.state {
            case .downloading, .queued:
                VDIconButton(symbol: "pause.fill", help: "Pause", size: 24) { model.pause(item) }
            case .paused where item.url != nil:
                VDIconButton(symbol: "play.fill", help: "Resume", size: 24) { model.resume(item) }
            case .completed:
                VDIconButton(symbol: "folder", help: "Show in Finder", size: 24) { model.reveal(item) }
            default:
                EmptyView()
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .onTapGesture {
            if item.state == .awaitingConfirmation { model.askToConfirm(item) } else { showProgress(item.id) }
        }
        // Finished files drag straight from the menu bar into Finder or a chat.
        .onDrag {
            guard item.state == .completed, let path = item.finalPath,
                  FileManager.default.fileExists(atPath: path) else { return NSItemProvider() }
            return NSItemProvider(contentsOf: URL(fileURLWithPath: path)) ?? NSItemProvider()
        }
    }

    private func detail(_ item: Transfer) -> String {
        switch item.state {
        case .downloading:
            let percent = item.fraction.map { String(format: "%.0f%%", $0 * 100) } ?? Format.bytes(item.received)
            return percent + " · " + Format.rate(item.speed)
        case .completed:
            return Format.bytes(max(item.total, item.received)) + " · " + Format.when(item.finishedAt ?? item.updatedAt)
        default:
            return item.state.shortStatusText
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Button("Open VeloDrop", action: openDownloads)
                .buttonStyle(VDPrimaryButtonStyle(compact: true))
            VDIconButton(symbol: "plus", help: "New Download", size: 26, action: newDownload)
            Spacer()
            Button {
                model.speedLimitMode.toggle()
            } label: {
                Image(systemName: "tortoise.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(model.speedLimitMode ? VD.orange : .secondary)
                    .frame(width: 26, height: 26)
                    .background(model.speedLimitMode ? VD.orange.opacity(0.12) : .clear,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(model.speedLimitMode ? "Turn Off Speed Limit" : "Limit Speed")
            Menu {
                if model.userTransfers.contains(where: { $0.state.running }) {
                    Button("Pause All") {
                        for item in model.userTransfers where item.state.running { model.pause(item) }
                    }
                }
                if model.userTransfers.contains(where: { $0.state == .paused && $0.url != nil }) {
                    Button("Resume All") {
                        for item in model.userTransfers where item.state == .paused { model.resume(item) }
                    }
                }
                Divider()
                if model.isTakeoverPaused {
                    Button("Resume Browser Takeover") { model.pauseTakeover(minutes: 0) }
                } else {
                    Button("Pause Browser Takeover for 30 Minutes") { model.pauseTakeover(minutes: 30) }
                    Button("Pause Browser Takeover for 2 Hours") { model.pauseTakeover(minutes: 120) }
                }
                Divider()
                Button("Settings…", action: openPreferences)
                Button("Quit VeloDrop") { NSApplication.shared.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 14))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More actions")
        }
        .padding(10)
    }
}

// MARK: - Site suggestion

/// Asks whether to leave a site in the browser after the user declined its
/// downloads several times, or VeloDrop repeatedly failed there.
struct SiteSuggestionView: View {
    let suggestion: SiteMemory.Suggestion
    let model: DownloadModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(VD.orange.opacity(0.14))
                    Image(systemName: suggestion.reason == .declines ? "hand.raised.fill" : "exclamationmark.shield.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(VD.orange)
                }
                .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Stop taking over downloads from \(suggestion.site)?")
                        .font(.system(size: 13.5, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("You can change this later in Settings → Browsers.")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
            HStack(spacing: 8) {
                Button("Ask Again in 30 Days") { model.answerSiteSuggestion(.askLater) }
                    .buttonStyle(VDSecondaryButtonStyle(compact: true))
                Spacer()
                Button("Keep Taking Over") { model.answerSiteSuggestion(.keepUsingVeloDrop) }
                    .buttonStyle(VDSecondaryButtonStyle(compact: true))
                Button("Use the Browser Here") { model.answerSiteSuggestion(.keepInBrowser) }
                    .buttonStyle(VDPrimaryButtonStyle(compact: true))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 30)
        .padding(.bottom, 16)
        .frame(width: 430)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var message: String {
        switch suggestion.reason {
        case .declines:
            String(localized: "You sent the last \(suggestion.count) downloads from this site back to the browser. VeloDrop can leave this site to the browser from now on.")
        case .failures:
            String(localized: "VeloDrop couldn’t download from this site \(suggestion.count) times, and the browser finished those downloads. The site may block download managers.")
        }
    }
}

// MARK: - Progress visuals

/// Completed pieces of a segmented download. Each connection fills its own
/// region, so the map shows what the parallel connections are doing.
struct PieceMapView: View {
    let map: PieceMap
    var tint: Color = VD.accent

    var body: some View {
        Canvas { context, size in
            let rows = map.count >= 24 ? 3 : 1
            let columns = max(1, min(64, Int((Double(map.count) / Double(rows)).rounded(.up))))
            let fractions = map.fractions(cells: rows * columns)
            let gap: CGFloat = 2
            let width = (size.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
            let height = (size.height - gap * CGFloat(rows - 1)) / CGFloat(rows)
            guard width > 0, height > 0 else { return }
            for (index, fraction) in fractions.enumerated() {
                let rect = CGRect(x: CGFloat(index % columns) * (width + gap),
                                  y: CGFloat(index / columns) * (height + gap),
                                  width: width, height: height)
                let path = Path(roundedRect: rect, cornerRadius: min(2, width / 3), style: .continuous)
                let color = fraction > 0 ? tint.opacity(0.28 + 0.72 * fraction) : Color.primary.opacity(0.08)
                context.fill(path, with: .color(color))
            }
        }
        .frame(height: map.count >= 24 ? 26 : 8)
        .accessibilityHidden(true)
    }
}

// MARK: - Window chrome

/// Lets the custom top bar move the window and respond to a title-bar
/// double-click the way the user configured in System Settings.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard event.clickCount == 2 else {
                window?.performDrag(with: event)
                return
            }
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "Minimize": window?.performMiniaturize(nil)
            case "None": break
            default: window?.performZoom(nil)
            }
        }
    }
}

struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .sidebar
    var blending: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blending
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blending
    }
}

extension View {
    /// Liquid Glass on macOS 26 when built with its SDK; a plain fill elsewhere.
    @ViewBuilder
    func vdGlass(cornerRadius: CGFloat, fallback: Color) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            self.background(fallback, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        #else
        self.background(fallback, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        #endif
    }
}
