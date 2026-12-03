import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VeloCore

// MARK: - New download

struct AddDownloadsView: View {
    let controller: LibraryController
    let initialText: String
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var checksum = ""
    @State private var error: String?
    /// nil saves each file to the default folder, or its file-type folder.
    @State private var folder: String?
    @State private var start: Start = .now
    @State private var startTime = ScheduleTime.next(hour: 1)
    @State private var choosingFolder = false

    enum Start: Hashable { case now, paused, scheduled }

    init(controller: LibraryController, initialText: String) {
        self.controller = controller
        self.initialText = initialText
        _text = State(initialValue: initialText)
    }

    private var model: DownloadModel { controller.model }

    var body: some View {
        let lines = LinkBatch.parse(text)
        let valid = lines.filter { $0.status == .valid }
        let invalid = lines.filter { $0.status == .invalid }
        let extractable = invalid.isEmpty ? [] : LinkBatch.links(in: text)
        let submitTitle: LocalizedStringKey = valid.count > 1 ? "Download \(valid.count) Files" : "Start Download"
        VStack(spacing: 0) {
            header
            VStack(alignment: .leading, spacing: 10) {
                PlainTextEditor(text: $text, focusOnAppear: true, selectAllOnAppear: !initialText.isEmpty)
                    .frame(height: 118)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(VD.hairline, lineWidth: 0.8)
                    )
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text(verbatim: "https://example.com/file.zip\nhttps://example.com/movie.mp4")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(Color.secondary.opacity(0.55))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .allowsHitTesting(false)
                        }
                    }
                if !lines.isEmpty {
                    preview(lines)
                }
                if !extractable.isEmpty {
                    HStack(spacing: 8) {
                        Label("Some lines are not links. VeloDrop found \(extractable.count) links in the text.",
                              systemImage: "wand.and.stars")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Keep Only the Links") {
                            text = extractable.map(\.absoluteString).joined(separator: "\n")
                        }
                        .buttonStyle(VDSecondaryButtonStyle(compact: true))
                    }
                }
                options
                if valid.count == 1 || !checksum.isEmpty {
                    TextField("SHA-256 (optional)", text: $checksum)
                        .textFieldStyle(.roundedBorder)
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.system(size: 11))
                        .foregroundStyle(VD.red)
                }
            }
            .padding(.horizontal, 20)

            Divider().overlay(VD.hairline).padding(.top, 16)
            HStack(spacing: 8) {
                Button {
                    let pasted = controller.clipboardLinks()
                    if pasted.isEmpty { NSSound.beep() }
                    else { text = text.isEmpty ? pasted : text + "\n" + pasted }
                } label: {
                    Label("Paste Links", systemImage: "doc.on.clipboard")
                }
                .buttonStyle(VDSecondaryButtonStyle())
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .buttonStyle(VDSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(submitTitle) {
                    submit(valid.compactMap(\.url))
                }
                .buttonStyle(VDPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(valid.isEmpty)
            }
            .padding(16)
        }
        .frame(width: 560)
        .background(Color(nsColor: .windowBackgroundColor))
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            if let url = try? result.get() { folder = url.path }
        }
        // Links dropped on the sheet are added to the list.
        .dropDestination(for: URL.self) { urls, _ in
            let links = urls.filter(Transfer.supports).map(\.absoluteString)
            guard !links.isEmpty else { return false }
            text = ([text] + links).filter { !$0.isEmpty }.joined(separator: "\n")
            return true
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(VD.accent.opacity(0.10))
                    .frame(width: 46, height: 46)
                Image(systemName: "plus")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(VD.accent)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Add Downloads")
                    .font(.system(size: 17, weight: .semibold))
                Text("Paste or drop links, one per line. Links on the clipboard are already filled in.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(20)
    }

    /// What will be added, with the lines that will be skipped and why.
    private func preview(_ lines: [LinkLine]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines) { line in
                    HStack(spacing: 8) {
                        switch line.status {
                        case .valid:
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(VD.green)
                            Text(line.fileName ?? line.text)
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(line.url?.host ?? "")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        case .duplicate:
                            Image(systemName: "equal.circle.fill").foregroundStyle(.secondary)
                            Text(line.fileName ?? line.text)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("Listed twice").font(.system(size: 10.5)).foregroundStyle(.tertiary)
                        case .invalid:
                            Image(systemName: "xmark.circle.fill").foregroundStyle(VD.red)
                            Text(line.text)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("Not an HTTP or HTTPS link").font(.system(size: 10.5)).foregroundStyle(VD.red.opacity(0.8))
                        }
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 11))
                }
            }
            .padding(10)
        }
        .frame(height: min(CGFloat(lines.count) * 21 + 20, 128))
        .background(VD.subtleFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var options: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text("Save to")
                    .font(.system(size: 11.5))
                Spacer()
                FolderMenu(selection: $folder, model: model, automaticTitle: "Automatic",
                           choose: { choosingFolder = true })
            }
            .padding(.vertical, 6)
            Divider().overlay(VD.hairline).padding(.leading, 24)
            HStack(spacing: 8) {
                Image(systemName: "clock")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text("Start")
                    .font(.system(size: 11.5))
                Spacer()
                if start == .scheduled {
                    DatePicker("Start Time", selection: $startTime, displayedComponents: [.hourAndMinute])
                        .labelsHidden()
                        .datePickerStyle(.field)
                        .fixedSize()
                }
                Picker("Start", selection: $start) {
                    Text("Now").tag(Start.now)
                    Text("Paused").tag(Start.paused)
                    Text("At a Time").tag(Start.scheduled)
                }
                .labelsHidden()
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .padding(.vertical, 6)
        }
        .padding(.horizontal, 12)
        .background(VD.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(VD.hairline, lineWidth: 0.8)
        )
    }

    private func submit(_ urls: [URL]) {
        let option: DownloadModel.StartOption
        switch start {
        case .now: option = .now
        case .paused: option = .paused
        case .scheduled:
            // The picker shows only a time, so take its next occurrence.
            let parts = Calendar.current.dateComponents([.hour, .minute], from: startTime)
            option = .at(ScheduleTime.next(hour: parts.hour ?? 1, minute: parts.minute ?? 0))
        }
        do {
            try model.add(urls, folder: folder, start: option, checksum: checksum.isEmpty ? nil : checksum)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// A folder picker in the style of a save panel: the folder's icon and name,
/// recent folders, and Choose Folder. The full path is in the tooltip.
struct FolderMenu: View {
    @Binding var selection: String?
    let model: DownloadModel
    var automaticTitle: LocalizedStringKey? = nil
    let choose: () -> Void

    var body: some View {
        Menu {
            if let automaticTitle {
                Button {
                    selection = nil
                } label: {
                    if selection == nil { Label(automaticTitle, systemImage: "checkmark") }
                    else { Text(automaticTitle) }
                }
                Divider()
            }
            let recent = ([model.defaultFolder] + model.recentFolders)
            ForEach(Array(NSOrderedSet(array: recent).compactMap { $0 as? String }), id: \.self) { path in
                Button {
                    selection = path
                } label: {
                    Label {
                        Text(FolderMenu.displayName(path))
                    } icon: {
                        Image(nsImage: FolderMenu.icon(path))
                    }
                }
                .help(path)
            }
            Divider()
            Button("Choose Folder…", action: choose)
        } label: {
            HStack(spacing: 5) {
                if let selection {
                    Image(nsImage: FolderMenu.icon(selection))
                    Text(FolderMenu.displayName(selection))
                } else if let automaticTitle {
                    Text(automaticTitle)
                }
            }
            .font(.system(size: 11.5))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(selection ?? model.defaultFolder)
    }

    static func displayName(_ path: String) -> String {
        FileManager.default.displayName(atPath: path)
    }

    static func icon(_ path: String) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: path)
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }
}

// MARK: - Start later

struct ScheduleSheet: View {
    let ids: [UUID]
    let controller: LibraryController
    @Environment(\.dismiss) private var dismiss
    @State private var date = ScheduleTime.next(hour: 1)

    private var items: [Transfer] { controller.model.userTransfers.filter { ids.contains($0.id) } }

    var body: some View {
        let items = self.items
        let summary: LocalizedStringKey = items.count == 1
            ? "“\(items.first?.displayName ?? "")” waits until then."
            : "\(items.count) downloads wait until then."
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(VD.purple.opacity(0.12))
                        .frame(width: 44, height: 44)
                    Image(systemName: "clock.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(VD.purple)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Start Later")
                        .font(.system(size: 17, weight: .semibold))
                    Text(summary)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            DatePicker("Start at", selection: $date, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.field)
                .font(.system(size: 12))
            HStack(spacing: 6) {
                quick("In 1 Hour", Date().addingTimeInterval(60 * 60))
                quick("Tonight at 1:00 AM", ScheduleTime.next(hour: 1))
                quick("Tomorrow at 9:00 AM", ScheduleTime.next(hour: 9, after: ScheduleTime.next(hour: 0)))
            }
            Text("Keep the Mac awake while downloading also keeps it awake until scheduled downloads start.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .buttonStyle(VDSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Schedule") {
                    controller.schedule(items, at: date)
                    dismiss()
                }
                .buttonStyle(VDPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(items.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func quick(_ title: LocalizedStringKey, _ value: Date) -> some View {
        Button(title) { date = value }
            .buttonStyle(VDSecondaryButtonStyle(compact: true))
    }
}

// MARK: - Delete downloads

struct DeleteDownloadsView: View {
    let ids: Set<UUID>
    let controller: LibraryController
    @Environment(\.dismiss) private var dismiss
    @AppStorage("deleteFilesByDefault") private var defaultFiles = true
    @State private var files = true
    @State private var remember = false
    @State private var deleting = false

    private var model: DownloadModel { controller.model }
    private var items: [Transfer] { model.userTransfers.filter { ids.contains($0.id) } }
    private var fileSizes: [Int64] { items.compactMap(model.deletableFileSize) }
    private var titleKey: LocalizedStringKey { items.count == 1 ? "Delete Download?" : "Delete Downloads?" }

    var body: some View {
        let fileSizes = fileSizes
        let active = items.filter { !$0.state.terminal }.count
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(VD.red.opacity(0.10))
                        .frame(width: 52, height: 52)
                    Image(systemName: "trash")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(VD.red)
                }
                Text(titleKey)
                    .font(.system(size: 17, weight: .semibold))
                VStack(spacing: 3) {
                    Text("\(items.count) history records")
                    if active > 0 {
                        Text("\(active) unfinished downloads will be stopped.")
                    }
                    Text("You can undo this with ⌘Z.")
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            .padding(.top, 22)
            .padding(.bottom, 18)

            VStack(spacing: 8) {
                if !fileSizes.isEmpty {
                    choice(title: "Delete Files and History",
                           detail: "\(fileSizes.count) files · \(Format.bytes(fileSizes.reduce(0, +))) will be moved to Trash.",
                           symbol: "trash", selected: files) { files = true }
                }
                choice(title: "Delete History Only",
                       detail: "Downloaded files will stay on disk.",
                       symbol: "clock.arrow.circlepath", selected: !files || fileSizes.isEmpty) { files = false }
            }
            .padding(.horizontal, 20)

            if !fileSizes.isEmpty {
                Toggle("Remember this choice", isOn: $remember)
                    .font(.system(size: 11))
                    .padding(.horizontal, 20)
                    .padding(.top, 15)
            }

            Divider().overlay(VD.hairline).padding(.top, 16)
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .buttonStyle(VDSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Delete", role: .destructive) {
                    if remember && !fileSizes.isEmpty { defaultFiles = files }
                    deleting = true
                    Task {
                        await model.delete(ids, files: files && !fileSizes.isEmpty, undoManager: controller.undoManager)
                        dismiss()
                    }
                }
                .buttonStyle(VDDestructiveButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(deleting || items.isEmpty)
            }
            .padding(16)
        }
        .frame(width: 440)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { files = defaultFiles }
        .interactiveDismissDisabled(deleting)
    }

    private func choice(title: LocalizedStringKey, detail: LocalizedStringKey,
                        symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(selected ? VD.accent : Color.secondary)
                Image(systemName: symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(selected ? VD.accent : .secondary)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
            }
            .padding(10)
            .background(selected ? VD.accent.opacity(0.07) : Color.primary.opacity(0.03),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? VD.accent.opacity(0.30) : VD.hairline, lineWidth: 0.8)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.vdPlain)
    }
}

struct ReplacementLinkView: View {
    let transfer: Transfer
    let model: DownloadModel
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var needsRestart = false
    @State private var checking = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Replace Download Link…").font(.headline)
            Text(transfer.name).lineLimit(1)
            TextField("New download URL", text: $link)
                .disabled(checking)
                .onChange(of: link) { needsRestart = false; error = nil }
            if needsRestart {
                Text("The existing data could not be verified for this link. Start a new download and keep the original task?")
                    .foregroundStyle(.secondary)
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                if checking { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { task?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button(needsRestart ? "Start New Download" : "Check Link") {
                    guard let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
                          Transfer.supports(url) else { error = TransferError.invalidURL.localizedDescription; return }
                    checking = true
                    task = Task {
                        defer { checking = false }
                        do {
                            let replaced = try await model.replaceLink(transfer.id, with: url, startFresh: needsRestart)
                            if replaced { dismiss() } else { needsRestart = true }
                        } catch { self.error = error.localizedDescription }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(checking || link.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onDisappear { task?.cancel() }
    }
}
