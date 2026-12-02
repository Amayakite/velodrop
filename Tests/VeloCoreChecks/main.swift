import Foundation
import VeloCore

func check(_ condition: Bool, _ line: Int = #line) {
    guard condition else { fatalError("Check failed at line \(line)") }
}

func checkThrows(_ work: () throws -> Void) {
    do {
        try work()
        fatalError("Expected an error")
    } catch {}
}

func checkBrowserInputCannotSetDestinationOrCredentials() throws {
    check(Transfer.safeName("../../some/evil.pkg") == "evil.pkg")
    check(Transfer.safeName("..") == "Download")
    check(!Transfer.supports(URL(string: "file:///tmp/test")!))
    check(!Transfer.supports(URL(string: "https://user:password@example.com/test")!))
}

func checkHandoffAndPublishKeepExistingFileAndQuarantine() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let workspace = Workspace(root: root.appendingPathComponent("state"),
                              destination: root.appendingPathComponent("Downloads"))
    try workspace.prepare()
    let item = try Transfer(url: URL(string: "https://example.com/report.pdf")!,
                            name: "report.pdf", fromBrowser: true, expectedBytes: 5)
    try workspace.submit(item, reserve: true)
    check(workspace.incoming().isEmpty)
    try workspace.activate(item.id)
    try workspace.activate(item.id)
    check(workspace.incoming().map(\.1) == [item])
    let declined = try Transfer(url: URL(string: "https://example.com/other.pdf")!,
                                name: "other.pdf", fromBrowser: true)
    try workspace.submit(declined, reserve: true)
    try workspace.abandon(declined.id)
    checkThrows { try workspace.activate(declined.id) }
    check(workspace.incoming().map(\.1) == [item])
    try workspace.update(item)
    check(workspace.read(item.id) == item)
    checkThrows { try workspace.submit(item) }

    try FileManager.default.createDirectory(at: workspace.destination, withIntermediateDirectories: true)
    let another = workspace.destination.appendingPathComponent(item.name)
    try Data("old".utf8).write(to: another)
    let stage = workspace.stage(item.id)
    try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
    let payload = stage.appendingPathComponent("payload")
    try Data("too long".utf8).write(to: payload)
    checkThrows { _ = try workspace.publish(item) }
    try Data("fresh".utf8).write(to: payload)
    let file = try workspace.publish(item)
    check(file.lastPathComponent == "report (2).pdf")
    check(try Data(contentsOf: another) == Data("old".utf8))
    check(try Data(contentsOf: file) == Data("fresh".utf8))
    check(getxattr(file.path, "com.apple.quarantine", nil, 0, 0, 0) > 0)
    check(workspace.recoveredOutput(item) == file)
    check(try workspace.publish(item) == file)
}

func checkBrowserHistoryAndRequestPrivacy() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let workspace = Workspace(root: root.appendingPathComponent("state"),
                              destination: root.appendingPathComponent("Downloads"))
    try workspace.prepare()
    let raw = URL(string: "https://example.com/report.zip?token=temporary#fragment")!
    var transfer = try Transfer(url: raw, name: "report.zip", fromBrowser: true)
    let headers = BrowserHeaders(["Cookie": "session=temporary", "Referer": "https://example.com/",
                                  "Host": "other.example", "Accept-Language": "en\nAnother: value"])
    check(headers.fields.count == 2)
    check(headers.requiresSession)
    check(transfer.sourceURL?.absoluteString == "https://example.com/report.zip")
    try workspace.submit(transfer, headers: headers)
    check(workspace.incoming().first?.2 == headers)
    transfer.url = nil
    transfer.state = .completed
    transfer.destinationPath = root.appendingPathComponent("Chosen").path
    try workspace.update(transfer)
    check(workspace.directory(for: transfer).lastPathComponent == "Chosen")
    let record = workspace.records.appendingPathComponent(transfer.id.uuidString + ".json")
    check(try !String(contentsOf: record, encoding: .utf8).contains("temporary"))
    try workspace.removeHistory(transfer)
    check(workspace.read(transfer.id) == nil)
    check(workspace.status(transfer.id)?.state == .completed)
    workspace.acknowledge(transfer.id)
    check(workspace.status(transfer.id) == nil)
}

func checkCollisionPoliciesAndBrowserOutcomes() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let workspace = Workspace(root: root.appendingPathComponent("state"), destination: root.appendingPathComponent("files"))
    try workspace.prepare()
    try FileManager.default.createDirectory(at: workspace.destination, withIntermediateDirectories: true)
    let target = workspace.destination.appendingPathComponent("report.pdf")
    try Data("original".utf8).write(to: target)
    var item = try Transfer(url: URL(string: "https://example.com/report.pdf")!, name: "report.pdf", fromBrowser: true)
    try FileManager.default.createDirectory(at: workspace.stage(item.id), withIntermediateDirectories: true)
    try Data("replacement".utf8).write(to: workspace.stage(item.id).appendingPathComponent("payload"))
    item.existingFilePolicy = .skip
    checkThrows { _ = try workspace.publish(item) }
    check(try Data(contentsOf: target) == Data("original".utf8))
    item.existingFilePolicy = .replace
    check(try workspace.publish(item) == target)
    check(try Data(contentsOf: target) == Data("replacement".utf8))
    check(workspace.ownsPublishedFile(target, id: item.id))
    check(workspace.recoveredOutput(item) == target)
    check(try workspace.publish(item) == target)
    item.state = .handedToBrowser
    try workspace.update(item)
    check(workspace.read(item.id)?.state == .handedToBrowser)
    check(workspace.status(item.id)?.state == .failed)
    try workspace.removeHistory(item)
    check(workspace.status(item.id)?.state == .failed)
    var canceled = try Transfer(url: URL(string: "https://example.com/cancel")!, name: "cancel", fromBrowser: true)
    canceled.state = .canceled
    try workspace.update(canceled)
    check(workspace.status(canceled.id)?.state == .canceled)
    // Optional additions must preserve records written before the redesign.
    let encoded = try JSONEncoder().encode(canceled)
    var old = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
    for key in ["existingFilePolicy", "priority", "speedLimit"] { old.removeValue(forKey: key) }
    check(try JSONDecoder().decode(Transfer.self, from: JSONSerialization.data(withJSONObject: old)).id == canceled.id)
}

func checkTerminalIntakeAndCommandInstall() throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? manager.removeItem(at: root) }
    let workspace = Workspace(root: root.appendingPathComponent("state"), destination: root.appendingPathComponent("files"))
    try workspace.prepare()
    let url = URL(string: "https://example.com/file.zip")!
    let browser = try Transfer(url: url, name: "Browser.zip", fromBrowser: true)
    try workspace.submit(browser)
    var terminal = try Transfer(url: url)
    terminal.destinationPath = root.appendingPathComponent("chosen dir").path
    terminal.connectionLimit = 16
    let batch = TerminalSubmission(transfers: [terminal], showWindow: false)
    try workspace.submit(batch)
    checkThrows { try workspace.submit(batch) }
    check(workspace.incoming().map(\.1) == [browser])
    let pending = workspace.terminalSubmissions()
    check(pending.count == 1 && pending[0].1.id == batch.id && !pending[0].1.showWindow)
    check(pending[0].1.transfers == [terminal])
    let permissions = try manager.attributesOfItem(atPath: pending[0].0.path)[.posixPermissions] as? NSNumber
    check(permissions?.intValue == 0o600)

    terminal.submittedFromTerminal = true
    terminal.state = .completed
    try workspace.update(terminal)
    try workspace.removeHistory(terminal)
    check(workspace.read(terminal.id) == nil && workspace.status(terminal.id)?.state == .completed)

    let bundle = root.appendingPathComponent("VeloDrop.app", isDirectory: true)
    let executable = BundleLayout.terminalCommand(in: bundle)
    try manager.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data().write(to: executable)
    try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    let otherBin = root.appendingPathComponent("other-bin", isDirectory: true)
    try manager.createDirectory(at: otherBin, withIntermediateDirectories: true)
    let otherShortCommand = otherBin.appendingPathComponent("vd")
    try manager.createSymbolicLink(atPath: otherShortCommand.path, withDestinationPath: "/missing-vd")
    let command = root.appendingPathComponent(".local/bin/velodrop")
    check(try !TerminalCommandInstaller.install(in: bundle, includeShortCommand: true, home: root, path: otherBin.path))
    check(try manager.destinationOfSymbolicLink(atPath: command.path) == executable.path)
    check(try manager.destinationOfSymbolicLink(atPath: otherShortCommand.path) == "/missing-vd")
    check(try !TerminalCommandInstaller.install(in: bundle, includeShortCommand: false, home: root, path: otherBin.path))
    try manager.removeItem(at: command)
    try Data("another command".utf8).write(to: command)
    checkThrows { _ = try TerminalCommandInstaller.install(in: bundle, includeShortCommand: false, home: root, path: otherBin.path) }
    check(try Data(contentsOf: command) == Data("another command".utf8))
}


func checkSiteRulesAndLearning() throws {
    check(SiteKey.host(from: "https://Downloads.Example.com:8443/path?q=1") == "downloads.example.com")
    check(SiteKey.host(from: "*.example.com") == "example.com")
    check(SiteKey.host(from: ".example.com.") == "example.com")
    check(SiteKey.host(from: "ftp://example.com") == nil)
    check(SiteKey.host(from: "   ") == nil)
    check(SiteKey.host(from: "https://user:pass@example.com") == nil)
    check(SiteKey.site(for: "dl.cdn.example.com") == "example.com")
    check(SiteKey.site(for: "a.files.example.co.uk") == "example.co.uk")
    check(SiteKey.site(for: "mirror.example.com.cn") == "example.com.cn")
    check(SiteKey.site(for: "someone.github.io") == "someone.github.io")
    check(SiteKey.site(for: "assets.someone.github.io") == "someone.github.io")
    check(SiteKey.site(for: "192.168.1.20") == "192.168.1.20")
    check(SiteKey.isLoopback("127.0.0.1") && SiteKey.isLoopback("localhost") && !SiteKey.isLoopback("example.com"))
    check(SiteKey.matches(host: "dl.example.com", rule: "example.com"))
    check(!SiteKey.matches(host: "badexample.com", rule: "example.com"))
    check(FileTypeList.parse("zip, .DMG ISO;zip *.pkg") == ["zip", "dmg", "iso", "pkg"])
    check(FileTypeList.parse("../etc tar.gz").isEmpty)

    // Rules written by 0.9 stay readable, and the text list becomes site rules.
    let legacy = Data(#"{"enabled":true,"minimumMiB":5,"excludedHosts":"a.com\nhttps://b.com/x, a.com"}"#.utf8)
    let decoded = try JSONDecoder().decode(BrowserRules.self, from: legacy)
    check(decoded.minimumMiB == 5 && decoded.siteRules.isEmpty && !decoded.takeUnknownSize && decoded.pausedUntil == nil)
    check(BrowserRules.legacyHosts(decoded.excludedHosts) == ["a.com", "b.com"])
    let rules = BrowserRules(siteRules: [SiteRule(host: "example.com", mode: .velodrop)],
                             skipExtensions: ["ics"], alwaysExtensions: ["dmg"], takeUnknownSize: true,
                             pausedUntil: 1_800_000_000_000)
    check(try JSONDecoder().decode(BrowserRules.self, from: JSONEncoder().encode(rules)) == rules)

    // Declines lead to one suggestion at the threshold; acceptance resets them.
    var memory = SiteMemory()
    let now = Date()
    check(memory.recordDecline(site: "example.com", at: now) == nil)
    check(memory.recordDecline(site: "example.com", at: now) == nil)
    memory.recordAcceptance(site: "example.com")
    check(memory.recordDecline(site: "example.com", at: now) == nil)
    check(memory.recordDecline(site: "example.com", at: now) == nil)
    let suggestion = memory.recordDecline(site: "example.com", at: now)
    check(suggestion?.reason == .declines && suggestion?.count == 3)
    // Old declines fall out of the window.
    var stale = SiteMemory()
    let old = now.addingTimeInterval(-SiteMemory.window - 60)
    _ = stale.recordDecline(site: "old.com", at: old)
    _ = stale.recordDecline(site: "old.com", at: old)
    check(stale.recordDecline(site: "old.com", at: now) == nil)
    // A quiet period suppresses suggestions.
    memory.quiet(site: "example.com", until: now.addingTimeInterval(3600))
    for _ in 0..<4 { check(memory.recordDecline(site: "example.com", at: now) == nil) }
    // Failures suggest sooner.
    check(memory.recordFailure(site: "fails.com", at: now) == nil)
    check(memory.recordFailure(site: "fails.com", at: now)?.reason == .failures)
    memory.resetCounts(site: "fails.com")
    check(memory.recordFailure(site: "fails.com", at: now) == nil)
    // Connection limits only shrink and survive a round trip.
    memory.limitConnections(site: "slow.com", to: 4)
    memory.limitConnections(site: "slow.com", to: 1)
    memory.limitConnections(site: "slow.com", to: 6)
    check(memory.connectionLimit(site: "slow.com") == 1)
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
    defer { try? FileManager.default.removeItem(at: file) }
    try memory.save(to: file)
    let loaded = SiteMemory.load(from: file)
    check(loaded.connectionLimit(site: "slow.com") == 1 && Set(loaded.sites.keys) == Set(memory.sites.keys))
    memory.clearConnectionLimits()
    check(memory.connectionLimits.isEmpty)

    // Commands from the popup reach the app through the inbox.
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let workspace = Workspace(root: root, destination: root.appendingPathComponent("Downloads"))
    try workspace.prepare()
    try workspace.submit(SiteCommand.site("example.com", mode: .browser))
    try workspace.submit(SiteCommand.pause(minutes: 99_999))
    let commands = workspace.siteCommands().map(\.1)
    check(commands.count == 2 && workspace.incoming().isEmpty && workspace.terminalSubmissions().isEmpty)
    check(commands.contains { $0.kind == .pause && $0.minutes == 24 * 60 })
}

func checkEngineDiagnostics() {
    check(EngineDiagnostics.httpStatus(from: "The response status is not successful. status=403") == 403)
    check(EngineDiagnostics.httpStatus(from: "Resource not found") == nil)
    check(EngineDiagnostics.httpStatus(from: nil) == nil)
    check(EngineDiagnostics.looksLikeWebPage(Data("\u{FEFF}  <!DOCTYPE html><html>".utf8)))
    check(EngineDiagnostics.looksLikeWebPage(Data("<html lang=en>".utf8)))
    check(!EngineDiagnostics.looksLikeWebPage(Data([0x50, 0x4B, 0x03, 0x04])))
    check(!EngineDiagnostics.looksLikeWebPage(Data("{\"html\": true}".utf8)))
    check(EngineDiagnostics.expectsWebPage(name: "page.HTML", mimeType: nil))
    check(EngineDiagnostics.expectsWebPage(name: "download", mimeType: "text/html"))
    check(!EngineDiagnostics.expectsWebPage(name: "archive.zip", mimeType: "application/zip"))
    check(EngineDiagnostics.isUnwritten(Data(count: 512)) && !EngineDiagnostics.isUnwritten(Data([0, 1])))

    let headers = BrowserHeaders(["user-agent": "Browser/1", "sec-fetch-mode": "navigate",
                                  "cookie": "a=b", "x-other": "dropped"])
    check(headers.userAgent == "Browser/1")
    check(headers.scopedFields == ["Sec-Fetch-Mode": "navigate", "Cookie": "a=b"])
}

func checkLibraryHelpers() throws {
    let lines = LinkBatch.parse("""
    https://example.com/a.zip

    not a link
    https://example.com/a.zip
    ftp://example.com/b.zip
    http://example.com/
    """)
    check(lines.map(\.status) == [.valid, .invalid, .duplicate, .invalid, .valid])
    check(lines[0].fileName == "a.zip" && lines[4].fileName == "example.com")
    check(LinkBatch.validURLs(in: "https://x.test/1\nhttps://x.test/1\nbad").count == 1)
    let found = LinkBatch.links(in: "Get https://example.com/one.dmg and notes.zip, or https://example.com/two.pkg.")
    check(found.map(\.lastPathComponent) == ["one.dmg", "two.pkg"])
    check(LinkBatch.links(in: "plain words only").isEmpty)

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let now = Date(timeIntervalSince1970: 1_780_000_000)
    let day: TimeInterval = 24 * 60 * 60
    check(DownloadGroup.of(now, now: now, calendar: calendar) == .today)
    check(DownloadGroup.of(now - day, now: now, calendar: calendar) == .yesterday)
    check(DownloadGroup.of(now - 4 * day, now: now, calendar: calendar) == .previousWeek)
    check(DownloadGroup.of(now - 20 * day, now: now, calendar: calendar) == .previousMonth)
    check(DownloadGroup.of(now - 90 * day, now: now, calendar: calendar) == .earlier)

    check(FileCategory(fileName: "Movie.MKV") == .video)
    check(FileCategory(fileName: "song.flac") == .audio)
    check(FileCategory(fileName: "photo.heic") == .image)
    check(FileCategory(fileName: "report.pdf") == .document)
    check(FileCategory(fileName: "installer.dmg") == .archive)
    check(FileCategory(fileName: "noextension") == nil)

    var a = try Transfer(url: URL(string: "https://example.com/a")!)
    var b = try Transfer(url: URL(string: "https://example.com/b")!)
    var c = try Transfer(url: URL(string: "https://example.com/c")!)
    a.queueOrder = 10; b.queueOrder = 20; c.queueOrder = 30
    check(QueueOrder.sorted([c, a, b]).map(\.id) == [a.id, b.id, c.id])
    c.priority = 1
    check(QueueOrder.sorted([a, b, c]).first?.id == c.id)
    c.priority = nil
    let moved = QueueOrder.move(c.id, before: a.id, in: [a.id, b.id, c.id])
    check(moved == [c.id, a.id, b.id])
    check(QueueOrder.move(a.id, before: nil, in: [a.id, b.id]) == [b.id, a.id])
    let positions = QueueOrder.positions(for: moved, current: [a, b, c])
    check(positions[c.id] == 10 && positions[a.id] == 11 && positions[b.id] == 12)

    let evening = calendar.date(from: DateComponents(year: 2026, month: 5, day: 1, hour: 22))!
    let start = ScheduleTime.next(hour: 1, after: evening, calendar: calendar)
    check(calendar.component(.hour, from: start) == 1 && start > evening && start.timeIntervalSince(evening) == 3 * 60 * 60)

    check(ZoomLevel.larger(than: 1) == 1.1 && ZoomLevel.smaller(than: 1) == 0.9)
    check(ZoomLevel.larger(than: 1.6) == 1.6 && ZoomLevel.smaller(than: 0.8) == 0.8)
    check(ZoomLevel.clamp(9) == 1.6 && ZoomLevel.clamp(.nan) == 1)

    // Records written by 0.10 have no queue or schedule fields.
    var old = try Transfer(url: URL(string: "https://example.com/old.zip")!)
    old.state = .paused
    var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
    json.removeValue(forKey: "queueOrder")
    json.removeValue(forKey: "startAt")
    let decoded = try JSONDecoder().decode(Transfer.self, from: JSONSerialization.data(withJSONObject: json))
    check(decoded.queueOrder == nil && decoded.startAt == nil && !decoded.isScheduled)
    old.startAt = Date()
    check(old.isScheduled)
}

try checkCollisionPoliciesAndBrowserOutcomes()
try checkBrowserInputCannotSetDestinationOrCredentials()
try checkHandoffAndPublishKeepExistingFileAndQuarantine()
try checkBrowserHistoryAndRequestPrivacy()
try checkTerminalIntakeAndCommandInstall()
try checkSiteRulesAndLearning()
checkEngineDiagnostics()
try checkLibraryHelpers()
print("Core checks passed.")
