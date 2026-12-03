import Foundation
import Testing
import VeloCore
@testable import VeloDrop

struct DownloadRecoveryTests {
    @Test @MainActor
    func testReconnectPreservesOnlyAutomaticWaiters() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = Workspace(root: directory, destination: directory.appendingPathComponent("downloads"))
        let model = DownloadModel(workspace: workspace, network: nil)
        defer { model.shutdown() }
        let url = URL(string: "https://example.org/file.bin")!
        let ids = try model.add([url, url])
        model.setNetworkAvailable(false)
        #expect(workspace.status(ids[0])?.state == .paused)
        #expect(workspace.read(ids[0])?.waitingForNetwork == true)
        model.pause(try #require(workspace.read(ids[1])))
        model.setNetworkAvailable(true)
        #expect(workspace.status(ids[0])?.state == .queued)
        #expect(workspace.status(ids[1])?.state == .paused)
        #expect(workspace.read(ids[1])?.waitingForNetwork == nil)
    }

    @Test func testReplacementRequiresRangeAndWholeRepresentationDigest() {
        let url = URL(string: "https://example.org/new")!
        let expected = String(repeating: "ab", count: 32)
        let digest = Data(repeating: 0xab, count: 32).base64EncodedString()
        let headers = ["Content-Range": "bytes 0-0/100", "Repr-Digest": "sha-256=:\(digest):"]
        let response = HTTPURLResponse(url: url, statusCode: 206, httpVersion: nil, headerFields: headers)!
        #expect(ReplacementLink.matches(response, bytes: 100, checksum: expected))
        #expect(!ReplacementLink.matches(response, bytes: 99, checksum: expected))
        #expect(!ReplacementLink.matches(response, bytes: 100, checksum: String(repeating: "00", count: 32)))
        let full = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers)!
        #expect(!ReplacementLink.matches(full, bytes: 100, checksum: expected))
    }
}

extension DownloadRecoveryTests {
    @Test @MainActor
    func testUnverifiedReplacementLeavesPartialUntouchedUntilUserRestarts() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = Workspace(root: root, destination: root.appendingPathComponent("files"))
        try workspace.prepare()
        var original = try Transfer(url: URL(string: "https://example.org/expired.zip")!)
        original.state = .failed
        original.received = 100
        try workspace.update(original)
        let stage = workspace.stage(original.id)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        let partial = stage.appendingPathComponent("payload")
        let bytes = Data(repeating: 37, count: 100)
        try bytes.write(to: partial)
        let model = DownloadModel(workspace: workspace, network: nil)
        defer { model.shutdown() }
        let replacement = URL(string: "https://example.org/renewed.zip")!
        let reused = try await model.replaceLink(original.id, with: replacement, startFresh: false)
        #expect(!reused)
        #expect(workspace.all().count == 1)
        #expect(workspace.read(original.id) == original)
        let restarted = try await model.replaceLink(original.id, with: replacement, startFresh: true)
        #expect(restarted)
        #expect(workspace.all().count == 2)
        #expect(workspace.read(original.id) == original)
        #expect(try Data(contentsOf: partial) == bytes)
    }

    @Test(arguments: [true, false]) @MainActor
    func testSaveToAnotherFolderDoesNotDownloadAgain(fromBrowser: Bool) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = Workspace(root: root, destination: root.appendingPathComponent("files"))
        try workspace.prepare()
        var original = try Transfer(url: URL(string: "https://example.org/archive.zip")!, name: "archive.zip", fromBrowser: fromBrowser)
        original.state = .failed
        original.readyToPublish = true
        original.diskFull = true
        try workspace.update(original)
        let stage = workspace.stage(original.id)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        let bytes = Data("finished download".utf8)
        try bytes.write(to: stage.appendingPathComponent("payload"))
        let model = DownloadModel(workspace: workspace, network: nil)
        defer { model.shutdown() }
        let output = root.appendingPathComponent("other volume")
        model.retrySaving(original, to: output)
        #expect(workspace.read(original.id)?.state == .completed)
        #expect(try Data(contentsOf: output.appendingPathComponent(original.name)) == bytes)
    }

    @Test func testBrowserCannotReplayAnUnverifiedDownload() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = Workspace(root: root, destination: root)
        try workspace.prepare()
        var original = try Transfer(url: URL(string: "https://example.org/archive.zip")!, name: "archive.zip", fromBrowser: true)
        original.state = .failed
        original.expectedSHA256 = String(repeating: "de", count: 32)
        try workspace.update(original)
        #expect(workspace.status(original.id)?.state == .canceled)
        #expect(workspace.read(original.id)?.state == .failed)
        try workspace.removeHistory(original)
        #expect(workspace.status(original.id)?.state == .canceled)
    }
}

extension DownloadRecoveryTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VELODROP_RECOVERY_FIXTURE"] != nil))
    @MainActor func testResumeWithRenewedURL() async throws {
        let environment = ProcessInfo.processInfo.environment
        let address = try #require(environment["VELODROP_RECOVERY_FIXTURE"])
        let base = try #require(URL(string: address))
        let checksum = try #require(environment["VELODROP_RECOVERY_SHA256"])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = Workspace(root: root, destination: root.appendingPathComponent("files"))
        let model = DownloadModel(workspace: workspace, network: nil)
        defer { model.shutdown() }
        let ids = try model.add([base.appendingPathComponent("original")], start: .paused, checksum: checksum)
        let id = try #require(ids.first)
        model.setConnections(id, count: 1)
        model.resume(try #require(workspace.read(id)))
        func waitFor(_ predicate: (Transfer) -> Bool) async throws -> Transfer {
            let deadline = ContinuousClock.now.advanced(by: .seconds(30))
            while ContinuousClock.now < deadline {
                if let item = workspace.read(id), predicate(item) { return item }
                try await Task.sleep(for: .milliseconds(100))
            }
            throw TransferError.engine("Task did not reach expected state: " + String(describing: workspace.read(id)?.state))
        }
        let downloading = try await waitFor { $0.state == .downloading && $0.received > 2_000_000 }
        model.pause(downloading)
        // Wait for aria2 to checkpoint its control file and exit.
        try await Task.sleep(for: .seconds(2))
        _ = try await URLSession.shared.data(from: base.appendingPathComponent("expire"))
        model.resume(try #require(workspace.read(id)))
        _ = try await waitFor { $0.state == .failed }
        let reused = try await model.replaceLink(id, with: base.appendingPathComponent("mirror"), startFresh: false)
        #expect(reused)
        let completed = try await waitFor { $0.state == .completed }
        #expect(completed.expectedSHA256 == checksum)
        #expect(workspace.all().count == 1)
    }
}
