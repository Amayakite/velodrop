import AppKit
import QuickLook
import SwiftUI
import UniformTypeIdentifiers
import VeloCore

struct DownloadsPanel: View {
    @Bindable var model: DownloadModel
    @Bindable var library: LibraryState
    let controller: LibraryController
    let openPreferences: () -> Void
    let openBrowserPreferences: () -> Void

    @State private var anchor: UUID?
    @State private var samples: [Double] = Array(repeating: 0, count: 44)
    @FocusState private var listFocused: Bool
    @FocusState private var searchFocused: Bool

    private let ticker = Timer.publish(every: 0.8, on: .main, in: .common).autoconnect()

    private var zoom: CGFloat { CGFloat(library.zoom) }

    private var visible: [Transfer] {
        let search = library.search
        let filtered = model.userTransfers.filter {
            library.scope.includes($0) && library.fileKind.includes($0) && (search.isEmpty ||
                $0.displayName.localizedStandardContains(search) ||
                $0.sourceURL?.host?.localizedStandardContains(search) == true)
        }
        // The waiting list shows the order downloads will start in.
        if library.scope == .waiting { return waitingOrder(filtered) }
        let sorted: [Transfer]
        switch library.sort {
        case .date: sorted = filtered.sorted { $0.createdAt < $1.createdAt }
        case .name: sorted = filtered.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        case .status: sorted = filtered.sorted { statusRank($0) < statusRank($1) }
        case .size: sorted = filtered.sorted { $0.total < $1.total }
        case .speed: sorted = filtered.sorted { $0.speed < $1.speed }
        }
        return library.ascending ? sorted : sorted.reversed()
    }

    private func waitingOrder(_ items: [Transfer]) -> [Transfer] {
        let confirming = items.filter { $0.state == .awaitingConfirmation }.sorted { $0.createdAt < $1.createdAt }
        let queued = QueueOrder.sorted(items.filter { $0.state == .queued })
        let scheduled = items.filter(\.isScheduled)
            .sorted { ($0.startAt ?? .distantFuture) < ($1.startAt ?? .distantFuture) }
        return confirming + queued + scheduled
    }

    private var monthStats: (bytes: Int64, count: Int) {
        let calendar = Calendar.current
        let now = Date()
        return model.userTransfers.reduce(into: (Int64(0), 0)) { result, item in
            guard item.state == .completed,
                  calendar.isDate(item.finishedAt ?? item.updatedAt, equalTo: now, toGranularity: .month) else { return }
            result.0 += max(item.received, item.total)
            result.1 += 1
        }
    }

    var body: some View {
        let items = visible
        ScrollViewReader { proxy in
            layout(items: items, proxy: proxy)
                .task(id: model.terminalSelection) {
                    let ids = model.terminalSelection
                    guard let first = ids.first else { return }
                    library.scope = .all
                    library.search = ""
                    library.fileKind = .all
                    anchor = first
                    listFocused = true
                    DispatchQueue.main.async {
                        guard model.terminalSelection == ids else { return }
                        proxy.scrollTo(first, anchor: .center)
                        model.clearTerminalSelection(ids)
                    }
                }
        }
        .environment(\.libraryZoom, zoom)
        .background(Color(nsColor: .textBackgroundColor))
        .sheet(item: $library.add) { request in
            AddDownloadsView(controller: controller, initialText: request.text)
        }
        .sheet(isPresented: $library.compactInspector) {
            VStack(spacing: 0) {
                inspectorPane
                Divider()
                Button("Done") { library.compactInspector = false }
                    .buttonStyle(VDSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(14)
            }
            .frame(width: 440, height: 520)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .sheet(item: $library.deletion) { request in DeleteDownloadsView(ids: request.ids, controller: controller) }
        .sheet(item: $library.scheduling) { request in ScheduleSheet(ids: request.ids, controller: controller) }
        .quickLookPreview($library.quickLookURL, in: library.quickLookItems)
        .onChange(of: library.quickLookURL) { _, url in controller.followQuickLook(url) }
        .onChange(of: model.userTransfers.map(\.id)) { _, ids in model.selectedDownloads.formIntersection(ids) }
        .onChange(of: items.map(\.id), initial: true) { _, ids in library.visibleIDs = ids }
        .onChange(of: library.focusSearch) { searchFocused = true }
        .onReceive(ticker) { _ in
            samples.append(Double(model.rate))
            if samples.count > 44 { samples.removeFirst(samples.count - 44) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshMissingFiles()
        }
        .onAppear { model.refreshMissingFiles() }
        .dropDestination(for: URL.self) { urls, _ in
            let links = urls.filter(Transfer.supports)
            guard !links.isEmpty else { return false }
            do {
                try model.add(links)
                model.post(links.count == 1 ? String(localized: "Added 1 download.")
                                            : String(localized: "Added \(links.count) downloads."))
                return true
            } catch {
                model.notice = error.localizedDescription
                return false
            }
        }
    }

    private func layout(items: [Transfer], proxy: ScrollViewProxy) -> some View {
        GeometryReader { geometry in
            // The top bar lives in the title bar. Its height comes from the
            // window's unified toolbar, which also centers the window buttons.
            let titlebarHeight = max(geometry.safeAreaInsets.top, 40)
            let canDockInspector = geometry.size.width >= 940
            let showsInspector = library.inspector && canDockInspector
            let canDockSidebar = geometry.size.width >= (showsInspector ? 1240 : 980)
            let showRates = items.contains { $0.state == .downloading }
            VStack(spacing: 0) {
                topBar(canDockSidebar: canDockSidebar, height: titlebarHeight)
                Divider().overlay(VD.hairline)
                HStack(spacing: 0) {
                    if library.sidebar && canDockSidebar {
                        DownloadSidebar(model: model, library: library, monthStats: monthStats)
                            .frame(width: 196)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                        Divider().overlay(VD.hairline)
                    }
                    content(items: items, showsSidebar: library.sidebar && canDockSidebar,
                            showRates: showRates, proxy: proxy)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if showsInspector {
                        Divider().overlay(VD.hairline)
                        inspectorPane
                            .frame(width: 294)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                Divider().overlay(VD.hairline)
                statusBar
            }
            .ignoresSafeArea(.container, edges: .top)
            .onChange(of: canDockInspector, initial: true) { _, value in library.canDockInspector = value }
        }
    }

    // MARK: - Top bar

    private func topBar(canDockSidebar: Bool, height: CGFloat) -> some View {
        HStack(spacing: 12) {
            if canDockSidebar {
                VDIconButton(symbol: "sidebar.left", help: "Toggle Sidebar (⌃⌘S)") { controller.toggleSidebar() }
            }
            BrandMark(size: 26)
            Text("VeloDrop")
                .font(.system(size: 15, weight: .semibold))
            Spacer(minLength: 8)
            searchField
            Button {
                controller.newDownload()
            } label: {
                Label("New Download", systemImage: "plus")
            }
            .buttonStyle(VDPrimaryButtonStyle())
            .help("New Download (⌘N)")
            VDIconButton(symbol: "gearshape", help: "Settings", action: openPreferences)
        }
        // Leave room for the close, minimize, and zoom buttons.
        .padding(.leading, 80)
        .padding(.trailing, 14)
        .frame(height: height)
        .background {
            ZStack {
                Color(nsColor: .windowBackgroundColor)
                WindowDragArea()
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("Search Downloads", text: Binding(get: { library.search }, set: setSearch))
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($searchFocused)
                .onKeyPress(.escape) {
                    // Escape clears the search, then returns to the list.
                    if library.search.isEmpty { listFocused = true } else { setSearch("") }
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    listFocused = true
                    moveSelection(1, extend: false, in: visible)
                    return .handled
                }
            if !library.search.isEmpty {
                Button {
                    setSearch("")
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .frame(width: 220, height: 28)
        .vdGlass(cornerRadius: 7, fallback: Color.primary.opacity(0.05))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(searchFocused ? VD.accent.opacity(0.6) : VD.hairline, lineWidth: searchFocused ? 1.2 : 0.8)
        )
        .help("Search Downloads (⌘F)")
    }

    private func setSearch(_ value: String) {
        guard library.search != value else { return }
        library.search = value
        model.selectedDownloads.removeAll()
        anchor = nil
    }

    // MARK: - Content

    private func content(items: [Transfer], showsSidebar: Bool, showRates: Bool, proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 0) {
            contentHeader(items: items, showsSidebar: showsSidebar)
            if items.isEmpty {
                emptyState
            } else {
                columnHeader(showRates: showRates)
                downloadList(items, showRates: showRates, proxy: proxy)
            }
        }
        .overlay(alignment: .bottom) { ToastStack(model: model) }
        .overlay {
            if library.zoomBadge {
                ZoomBadge(zoom: library.zoom)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .animation(.easeOut(duration: 0.18), value: library.zoomBadge)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func contentHeader(items: [Transfer], showsSidebar: Bool) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if showsSidebar {
                    Text(library.scope.title).font(.system(size: 21, weight: .bold))
                } else {
                    scopeMenu
                }
                Group {
                    if library.scope == .waiting && model.queue.count > 1 {
                        Text("\(items.count) downloads · Drag to change the order")
                    } else {
                        Text("\(items.count) downloads")
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            Spacer(minLength: 8)
            if library.scope != .waiting {
                Menu {
                    ForEach(SortField.allCases) { field in
                        Button {
                            chooseSort(field)
                        } label: {
                            if library.sort == field {
                                Label(field.title, systemImage: library.ascending ? "chevron.up" : "chevron.down")
                            } else {
                                Text(field.title)
                            }
                        }
                    }
                } label: {
                    pillMenuLabel(Text(library.sort.title), symbol: "arrow.up.arrow.down")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            Menu {
                ForEach(FileKindFilter.allCases) { kind in
                    Button {
                        library.fileKind = kind
                        model.selectedDownloads.removeAll()
                    } label: {
                        if library.fileKind == kind { Label(kind.title, systemImage: "checkmark") }
                        else { Text(kind.title) }
                    }
                }
            } label: {
                pillMenuLabel(Text(library.fileKind.title), symbol: "line.3.horizontal.decrease")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            if !model.selectedDownloads.isEmpty {
                let count = model.selectedDownloads.count
                let deleteTitle: LocalizedStringKey = count == 1 ? "Delete…" : "Delete \(count)…"
                Button {
                    controller.delete(controller.selection)
                } label: {
                    Label(deleteTitle, systemImage: "trash")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(VD.red)
                        .padding(.horizontal, 9)
                        .frame(height: 25)
                        .background(VD.red.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("Delete (⌫)")
            }
            VDIconButton(symbol: library.canDockInspector ? "sidebar.right" : "info.circle",
                         help: "Download Details (⌥⌘I)") { controller.toggleInspector() }
                .disabled(items.isEmpty)
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    private var scopeMenu: some View {
        Menu {
            ForEach(DownloadScope.allCases) { category in
                Button { controller.show(category) } label: {
                    Label(category.title, systemImage: library.scope == category ? "checkmark" : category.symbol)
                }
            }
        } label: {
            HStack(spacing: 7) {
                Text(library.scope.title).font(.system(size: 21, weight: .bold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Download Categories")
    }

    private func pillMenuLabel(_ title: Text, symbol: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.secondary)
            title
                .font(.system(size: 11, weight: .medium))
            Image(systemName: "chevron.down")
                .font(.system(size: 7.5, weight: .bold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 9)
        .frame(height: 25)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .strokeBorder(VD.hairline, lineWidth: 0.8)
        )
    }

    private func columnHeader(showRates: Bool) -> some View {
        let metrics = ColumnMetrics(zoom: zoom)
        return HStack(spacing: metrics.spacing) {
            sortHeader("Name", field: .name, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            sortHeader("Status", field: .status, alignment: .leading)
                .frame(width: metrics.status, alignment: .leading)
            sortHeader("Size", field: .size, alignment: .trailing)
                .frame(width: metrics.size, alignment: .trailing)
            if showRates {
                sortHeader("Speed", field: .speed, alignment: .trailing)
                    .frame(width: metrics.speed, alignment: .trailing)
                Text("Remaining")
                    .frame(width: metrics.remaining, alignment: .trailing)
            }
            Color.clear
                .frame(width: metrics.actions)
        }
        .zoomFont(10.5, weight: .medium)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 18)
        .frame(height: 24 * zoom)
    }

    private func sortHeader(_ title: LocalizedStringKey, field: SortField, alignment: Alignment) -> some View {
        Button {
            chooseSort(field)
        } label: {
            HStack(spacing: 3) {
                Text(title)
                if library.sort == field && library.scope != .waiting {
                    Image(systemName: library.ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 7.5 * zoom, weight: .bold))
                }
            }
            .frame(maxWidth: .infinity, alignment: alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(library.sort == field ? .primary : .secondary)
        .disabled(library.scope == .waiting)
    }

    // MARK: - List

    private struct ListSection: Identifiable {
        let id: String
        let title: LocalizedStringKey?
        let items: [Transfer]
    }

    /// Sections like Finder's: by date when sorted by date, and by what the
    /// downloads wait for in the waiting list.
    private func sections(_ items: [Transfer]) -> [ListSection] {
        if library.scope == .waiting {
            let groups: [(String, LocalizedStringKey, [Transfer])] = [
                ("confirm", "Waiting for Confirmation", items.filter { $0.state == .awaitingConfirmation }),
                ("queue", "Up Next", items.filter { $0.state == .queued }),
                ("scheduled", "Scheduled", items.filter(\.isScheduled)),
            ]
            return groups.filter { !$0.2.isEmpty }.map { ListSection(id: $0.0, title: $0.1, items: $0.2) }
        }
        guard library.sort == .date else { return [ListSection(id: "all", title: nil, items: items)] }
        var result: [ListSection] = []
        var current: (DownloadGroup, [Transfer])?
        let now = Date()
        for item in items {
            let group = DownloadGroup.of(item.createdAt, now: now)
            if let open = current, open.0 == group {
                current?.1.append(item)
            } else {
                if let open = current { result.append(section(open.0, open.1, index: result.count)) }
                current = (group, [item])
            }
        }
        if let open = current { result.append(section(open.0, open.1, index: result.count)) }
        return result
    }

    private func section(_ group: DownloadGroup, _ items: [Transfer], index: Int) -> ListSection {
        let title: LocalizedStringKey
        switch group {
        case .today: title = "Today"
        case .yesterday: title = "Yesterday"
        case .previousWeek: title = "Previous 7 Days"
        case .previousMonth: title = "Previous 30 Days"
        case .earlier: title = "Earlier"
        }
        return ListSection(id: "\(group.rawValue)-\(index)", title: title, items: items)
    }

    private func downloadList(_ items: [Transfer], showRates: Bool, proxy: ScrollViewProxy) -> some View {
        let queueIndex = Dictionary(uniqueKeysWithValues: model.queue.enumerated().map { ($0.element.id, $0.offset) })
        let reorderable = library.scope == .waiting
        return ScrollView {
            LazyVStack(spacing: 3 * zoom, pinnedViews: [.sectionHeaders]) {
                ForEach(sections(items)) { section in
                    Section {
                        ForEach(section.items) { item in
                            DownloadRow(
                                transfer: item,
                                controller: controller,
                                selected: model.selectedDownloads.contains(item.id),
                                showRates: showRates,
                                queuePosition: item.state == .queued ? queueIndex[item.id] : nil,
                                select: { modifiers in select(item, modifiers: modifiers, in: items) }
                            )
                            .environment(\.queueReorderable, reorderable)
                            .id(item.id)
                        }
                    } header: {
                        if let title = section.title {
                            sectionHeader(title, count: section.items.count)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 2)
            .padding(.bottom, 64)
            .animation(.snappy(duration: 0.22), value: items.map(\.id))
        }
        .focusable()
        .focused($listFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
            let down = press.key == .downArrow
            if press.modifiers.contains(.command) {
                // ⌘↓ opens, as in Finder.
                if down { controller.open(controller.selection) }
                return .handled
            }
            if press.modifiers.contains(.option) {
                jump(toEnd: down, in: items, proxy: proxy)
                return .handled
            }
            moveSelection(down ? 1 : -1, extend: press.modifiers.contains(.shift), in: items, proxy: proxy)
            return .handled
        }
        .onKeyPress(keys: [.home, .end]) { press in
            jump(toEnd: press.key == .end, in: items, proxy: proxy)
            return .handled
        }
        .onKeyPress(.space) {
            controller.toggleQuickLook()
            return .handled
        }
        .onKeyPress(.escape) {
            guard !model.selectedDownloads.isEmpty else { return .ignored }
            model.selectedDownloads.removeAll()
            return .handled
        }
        .onKeyPress(.return) {
            controller.open(controller.selection)
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "a"), phases: .down) { press in
            guard press.modifiers.contains(.command) else { return .ignored }
            model.selectedDownloads = Set(items.map(\.id))
            return .handled
        }
        .onDeleteCommand { controller.delete(controller.selection) }
        .onCopyCommand {
            let links = controller.selection.compactMap { model.link(for: $0)?.absoluteString }
            return links.isEmpty ? [] : [NSItemProvider(object: links.joined(separator: "\n") as NSString)]
        }
        .onPasteCommand(of: [.url, .plainText]) { _ in controller.pasteLinks() }
        .accessibilityLabel("Download list")
    }

    private func sectionHeader(_ title: LocalizedStringKey, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .zoomFont(11, weight: .semibold)
            Text("\(count)")
                .zoomFont(10, weight: .medium)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
            Spacer()
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.top, 8 * zoom)
        .padding(.bottom, 4 * zoom)
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.97))
    }

    private var emptyState: some View {
        let libraryEmpty = model.userTransfers.isEmpty
        return VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(VD.accent.opacity(0.07))
                    .frame(width: 96, height: 96)
                Circle()
                    .strokeBorder(VD.accent.opacity(0.10), lineWidth: 1)
                    .frame(width: 76, height: 76)
                BrandMark(size: 50)
            }
            .padding(.bottom, 4)
            Text(libraryEmpty ? "No downloads yet" : "No matching downloads")
                .font(.system(size: 16, weight: .semibold))
            Text(libraryEmpty
                 ? "Add a link, drop one here, or download a file from your browser."
                 : "Try a different category, search, or file type.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
            if libraryEmpty {
                HStack(spacing: 8) {
                    Button {
                        controller.newDownload()
                    } label: {
                        Label("New Download", systemImage: "plus")
                    }
                    .buttonStyle(VDPrimaryButtonStyle())
                    Button("Browser Settings…", action: openBrowserPreferences)
                        .buttonStyle(VDSecondaryButtonStyle())
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 20)
    }

    private var inspectorPane: some View {
        Group {
            if controller.selection.count == 1, let item = controller.selection.first {
                TransferInspector(transfer: item, controller: controller)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(.tertiary)
                    let count = model.selectedDownloads.count
                    let hint: LocalizedStringKey = count > 1 ? "\(count) downloads selected."
                                                             : "Select a download to see its details."
                    Text(hint)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 180)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Status bar

    private var statusBar: some View {
        HStack(spacing: 9) {
            Circle()
                .fill(model.activeCount > 0 ? VD.green : Color.secondary.opacity(0.5))
                .frame(width: 6, height: 6)
                .shadow(color: model.activeCount > 0 ? VD.green.opacity(0.6) : .clear, radius: 3)
            Text(model.activeCount > 0 ? "\(model.activeCount) active" : "No active downloads")
                .monospacedDigit()
            if model.activeCount > 0 {
                SpeedSparkline(samples: samples)
                Text(Format.compactRate(model.rate))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(VD.accent)
                    .monospacedDigit()
            }
            let scheduled = model.userTransfers.filter(\.isScheduled).count
            if scheduled > 0 {
                Label("\(scheduled) scheduled", systemImage: "clock")
                    .monospacedDigit()
            }
            Spacer(minLength: 10)
            if !model.selectedDownloads.isEmpty {
                Text("\(model.selectedDownloads.count) selected")
                    .monospacedDigit()
            }
            if abs(library.zoom - 1) > 0.001 {
                Button {
                    controller.resetZoom()
                } label: {
                    Text(verbatim: "\(Int((library.zoom * 100).rounded()))%")
                }
                    .buttonStyle(.plain)
                    .monospacedDigit()
                    .help("Actual Size (⌘0)")
            }
            Divider().frame(height: 12)
            speedLimitButton
            VDIconButton(symbol: "folder", help: "Downloads folder", size: 22) {
                NSWorkspace.shared.open(URL(fileURLWithPath: model.defaultFolder))
            }
            Menu {
                Button("Pause All") { controller.pauseAll() }
                    .disabled(!model.userTransfers.contains { $0.state.running })
                Button("Resume All") { controller.resumeAll() }
                    .disabled(!model.userTransfers.contains { $0.state == .paused && $0.url != nil })
                Divider()
                Button("Clear Finished Downloads") { controller.clearFinished() }
                    .disabled(!model.userTransfers.contains { $0.state.terminal })
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More actions")
        }
        .font(.system(size: 10.5))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .frame(height: 30)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    /// The tortoise switches the quick speed limit, like the one in Transmission.
    private var speedLimitButton: some View {
        Button {
            controller.setSpeedLimitMode(!model.speedLimitMode)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "tortoise.fill")
                    .font(.system(size: 11, weight: .medium))
                if model.speedLimitMode {
                    Text(Format.rate(model.speedLimitModeRate))
                        .font(.system(size: 10, weight: .semibold))
                        .monospacedDigit()
                }
            }
            .foregroundStyle(model.speedLimitMode ? VD.orange : .secondary)
            .padding(.horizontal, 6)
            .frame(height: 22)
            .background(model.speedLimitMode ? VD.orange.opacity(0.12) : .clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(model.speedLimitMode ? "Turn Off Speed Limit (⇧⌘T)" : "Limit Speed (⇧⌘T)")
    }

    // MARK: - Interaction

    private func chooseSort(_ field: SortField) {
        if library.sort == field {
            library.ascending.toggle()
        } else {
            library.sort = field
            library.ascending = field == .name
        }
    }

    private func select(_ item: Transfer, modifiers: EventModifiers, in items: [Transfer]) {
        listFocused = true
        if modifiers.contains(.command) {
            if model.selectedDownloads.contains(item.id) { model.selectedDownloads.remove(item.id) }
            else { model.selectedDownloads.insert(item.id) }
            anchor = item.id
        } else if modifiers.contains(.shift), let anchor,
                  let from = items.firstIndex(where: { $0.id == anchor }),
                  let to = items.firstIndex(where: { $0.id == item.id }) {
            model.selectedDownloads = Set(items[min(from, to)...max(from, to)].map(\.id))
        } else {
            model.selectedDownloads = [item.id]
            anchor = item.id
        }
    }

    private func moveSelection(_ delta: Int, extend: Bool, in items: [Transfer], proxy: ScrollViewProxy? = nil) {
        guard !items.isEmpty else { return }
        listFocused = true
        // The cursor is the end of the selection that moves.
        let cursorID = extend ? (lastMoved ?? anchor) : (delta > 0 ? lastSelected(in: items) : firstSelected(in: items))
        let current = cursorID.flatMap { id in items.firstIndex(where: { $0.id == id }) }
        let next = min(max((current ?? (delta > 0 ? -1 : items.count)) + delta, 0), items.count - 1)
        let id = items[next].id
        if extend, let anchor, let from = items.firstIndex(where: { $0.id == anchor }) {
            model.selectedDownloads = Set(items[min(from, next)...max(from, next)].map(\.id))
        } else {
            model.selectedDownloads = [id]
            anchor = id
        }
        lastMoved = id
        proxy?.scrollTo(id)
    }

    @State private var lastMoved: UUID?

    private func firstSelected(in items: [Transfer]) -> UUID? {
        items.first { model.selectedDownloads.contains($0.id) }?.id
    }

    private func lastSelected(in items: [Transfer]) -> UUID? {
        items.last { model.selectedDownloads.contains($0.id) }?.id
    }

    private func jump(toEnd: Bool, in items: [Transfer], proxy: ScrollViewProxy) {
        guard let target = toEnd ? items.last : items.first else { return }
        listFocused = true
        model.selectedDownloads = [target.id]
        anchor = target.id
        lastMoved = target.id
        proxy.scrollTo(target.id)
    }

    private func statusRank(_ item: Transfer) -> Int {
        switch item.state {
        case .downloading: 0
        case .queued: 1
        case .awaitingConfirmation: 2
        case .paused: item.isScheduled ? 3 : 4
        case .failed: 5
        case .completed: 6
        case .handedToBrowser: 7
        case .canceled: 8
        }
    }
}

private struct QueueReorderableKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether waiting downloads can be dragged to change the queue order.
    var queueReorderable: Bool {
        get { self[QueueReorderableKey.self] }
        set { self[QueueReorderableKey.self] = newValue }
    }
}

// MARK: - Messages

struct ToastStack: View {
    let model: DownloadModel

    var body: some View {
        VStack(spacing: 6) {
            ForEach(model.toasts) { toast in
                ToastView(toast: toast) { model.dismissToast(toast.id) }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 14)
        .animation(.snappy(duration: 0.25), value: model.toasts.map(\.id))
    }
}

private struct ToastView: View {
    let toast: DownloadModel.Toast
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: toast.style == .warning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(toast.style == .warning ? VD.orange : VD.green)
            Text(toast.message)
                .font(.system(size: 12))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            if let title = toast.actionTitle, let action = toast.action {
                Button(title) {
                    action()
                    dismiss()
                }
                .buttonStyle(VDSecondaryButtonStyle(compact: true))
            }
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .frame(maxWidth: 520)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(toast.style == .warning ? VD.orange.opacity(0.3) : VD.hairline, lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(0.12), radius: 10, x: 0, y: 4)
    }
}

private struct ZoomBadge: View {
    let zoom: Double

    var body: some View {
        Text(verbatim: "\(Int((zoom * 100).rounded()))%")
            .font(.system(size: 20, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.15), radius: 12, x: 0, y: 4)
            .allowsHitTesting(false)
    }
}

// MARK: - Sidebar

private struct DownloadSidebar: View {
    let model: DownloadModel
    let library: LibraryState
    let monthStats: (bytes: Int64, count: Int)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionEyebrow(text: "Library")
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 7)
            VStack(spacing: 2) {
                ForEach(Array(DownloadScope.allCases.enumerated()), id: \.element) { index, category in
                    SidebarRow(category: category,
                               count: model.userTransfers.filter(category.includes).count,
                               selected: library.scope == category) {
                        library.setScope(category, model: model)
                    }
                    .help(Text(verbatim: "⌘\(index + 1)"))
                }
            }
            .padding(.horizontal, 8)
            Spacer(minLength: 12)
            monthlyCard
                .padding(10)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(VisualEffectBackground(material: .sidebar))
    }

    private var monthlyCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionEyebrow(text: "This Month")
            Text(Format.bytes(monthStats.bytes))
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text("\(monthStats.count) finished")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(VD.card.opacity(0.6), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(VD.hairline, lineWidth: 0.8)
        )
    }
}

private struct SidebarRow: View {
    let category: DownloadScope
    let count: Int
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: category.symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(selected ? Color.white : category.tint)
                    .frame(width: 17)
                Text(category.title)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.white : Color.primary)
                Spacer(minLength: 4)
                Text(count > 0 ? "\(count)" : "—")
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(VD.accentGradient)
                        .shadow(color: VD.accent.opacity(0.22), radius: 4, x: 0, y: 1)
                } else if hovering {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Inspector

struct TransferInspector: View {
    let transfer: Transfer
    let controller: LibraryController

    private var model: DownloadModel { controller.model }

    var body: some View {
        let missing = model.isMissing(transfer)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 11) {
                    FileIconTile(transfer: transfer, size: 50, missing: missing)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(transfer.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(2)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        if transfer.isScheduled {
                            StatusBadge(state: .awaitingConfirmation, text: "Scheduled")
                        } else {
                            StatusBadge(state: transfer.state, text: transfer.state.shortStatusKey)
                        }
                    }
                }

                if missing {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("This file was moved or deleted after it finished.", systemImage: "questionmark.folder")
                            .font(.system(size: 11))
                            .foregroundStyle(VD.orange)
                            .fixedSize(horizontal: false, vertical: true)
                        if model.canDownloadAgain(transfer) {
                            Button("Download Again") { model.downloadAgain([transfer]) }
                                .buttonStyle(VDPrimaryButtonStyle(compact: true))
                        }
                    }
                }

                if let start = transfer.startAt, transfer.isScheduled {
                    HStack(spacing: 8) {
                        Label("Starts \(Format.startTime(start))", systemImage: "clock")
                            .font(.system(size: 11.5, weight: .medium))
                        Spacer()
                        Button("Start Now") { model.resume(transfer) }
                            .buttonStyle(VDSecondaryButtonStyle(compact: true))
                    }
                    .vdCard(padding: 10)
                }

                if transfer.state == .downloading || (transfer.state == .paused && !transfer.isScheduled) {
                    progressCard
                }

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7)], spacing: 7) {
                    let size = max(transfer.received, transfer.total)
                    if size > 0 {
                        StatTile(title: "File Size", value: Format.bytes(size), symbol: "externaldrive")
                    }
                    StatTile(title: "Added", value: Format.when(transfer.createdAt),
                             symbol: "calendar")
                    if let finished = transfer.finishedAt, transfer.state == .completed {
                        StatTile(title: "Finished", value: Format.when(finished), symbol: "checkmark.circle")
                    }
                    if let browser = transfer.sourceBrowser {
                        StatTile(title: "Browser", value: browser.name, symbol: "globe")
                    }
                    if transfer.state == .downloading || transfer.state == .paused {
                        StatTile(title: "Connections",
                                 value: "\(transfer.connections) / \(model.effectiveConnections(transfer))",
                                 symbol: "point.3.connected.trianglepath.dotted")
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    SectionEyebrow(text: "Location")
                    Text(transfer.finalPath ?? model.workspace.directory(for: transfer).path)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    if transfer.state == .completed && !missing {
                        HStack(spacing: 6) {
                            Button("Show in Finder") { model.reveal(transfer) }
                                .buttonStyle(VDSecondaryButtonStyle(compact: true))
                            Button("Quick Look") { controller.toggleQuickLook([transfer]) }
                                .buttonStyle(VDSecondaryButtonStyle(compact: true))
                            Button("Open File") { model.openFile(transfer) }
                                .buttonStyle(VDSecondaryButtonStyle(compact: true))
                        }
                    }
                }

                if let source = transfer.sourceURL {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            SectionEyebrow(text: "Source")
                            Spacer()
                            Button {
                                model.copyLinks([transfer])
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 10))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help("Copy Link (⌥⌘C)")
                        }
                        Text(source.host ?? "")
                            .font(.system(size: 11, weight: .medium))
                        Text(source.absoluteString)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                }

                if transfer.state == .failed {
                    if let message = transfer.message {
                        Text(message)
                            .font(.system(size: 10.5))
                            .foregroundStyle(VD.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    FailureActions(transfer: transfer, model: model)
                }

                Divider().overlay(VD.hairline)

                HStack(spacing: 6) {
                    Button("Download Details") { model.onProgress?(transfer.id) }
                        .buttonStyle(VDSecondaryButtonStyle(compact: true))
                    Spacer()
                    if transfer.state.running {
                        Button("Pause") { model.pause(transfer) }
                            .buttonStyle(VDPrimaryButtonStyle(compact: true))
                    } else if transfer.state == .paused && !transfer.isScheduled {
                        Button("Resume") { model.resume(transfer) }
                            .buttonStyle(VDPrimaryButtonStyle(compact: true))
                    } else if transfer.state == .awaitingConfirmation {
                        Button("Confirm…") { model.askToConfirm(transfer) }
                            .buttonStyle(VDPrimaryButtonStyle(compact: true))
                    }
                }
            }
            .padding(14)
        }
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(transfer.fraction.map { String(format: "%.0f%%", $0 * 100) } ?? "—")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.snappy, value: transfer.fraction)
                Spacer()
                Text(transfer.state == .downloading ? Format.rate(transfer.speed) : "—")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(VD.accent)
                    .monospacedDigit()
            }
            VDProgressBar(fraction: transfer.fraction, tint: transfer.state.tint, height: 6)
            HStack {
                Text(transfer.total > 0
                     ? String(localized: "\(Format.bytes(transfer.received)) of \(Format.bytes(transfer.total))")
                     : Format.bytes(transfer.received))
                Spacer()
                Text(transfer.remainingText)
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .padding(11)
        .background(VD.subtleFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(VD.hairline.opacity(0.6), lineWidth: 0.7)
        )
    }
}

/// Next steps after a failure, so a failed download is not a dead end.
struct FailureActions: View {
    let transfer: Transfer
    let model: DownloadModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionEyebrow(text: "What You Can Try")
            if transfer.url != nil {
                Button("Retry") { model.resume(transfer) }
                    .buttonStyle(VDPrimaryButtonStyle(compact: true))
                if model.effectiveConnections(transfer) > 1 {
                    Button("Retry with One Connection") { model.retrySingleConnection(transfer) }
                        .buttonStyle(VDSecondaryButtonStyle(compact: true))
                        .help("Some servers refuse several connections to the same file.")
                }
            }
            if !transfer.fromBrowser, model.link(for: transfer) != nil {
                Button("Download in Browser") { model.openLinkInBrowser(transfer) }
                    .buttonStyle(VDSecondaryButtonStyle(compact: true))
            }
            if transfer.fromBrowser, transfer.referringPage != nil || transfer.sourceURL != nil {
                Button("Open Download Page") { model.openDownloadPage(transfer) }
                    .buttonStyle(VDSecondaryButtonStyle(compact: true))
            }
            if transfer.fromBrowser, let site = model.siteKey(transfer),
               !model.siteRules.contains(where: { SiteKey.matches(host: site, rule: $0.host) }) {
                Button("Always Use the Browser for \(site)") { model.keepSiteInBrowser(transfer) }
                    .buttonStyle(VDSecondaryButtonStyle(compact: true))
            }
        }
    }
}
