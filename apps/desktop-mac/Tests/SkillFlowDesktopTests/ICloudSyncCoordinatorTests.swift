import Foundation
import XCTest

@testable import SkillFlowDesktop

@MainActor
final class ICloudSyncCoordinatorTests: XCTestCase {
    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw TestError.timeout }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func testPlaceholderRequestsDownloadAndPreventsImportAndPushEvenIfDownloadFails() async throws {
        let root = try temporaryRoot()
        let sources = root.appendingPathComponent("sources")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: false)
        let placeholder = sources.appendingPathComponent(".alpha.json.icloud")
        try Data().write(to: placeholder)
        let meta = root.appendingPathComponent("manifest-meta.json")
        try Data("{}".utf8).write(to: meta)
        let requested = XCTestExpectation(description: "Requested the original file")
        let adapter = ICloudDriveFileAdapter(rootURL: root, hasUbiquityIdentity: { true }) { url in
            XCTAssertEqual(url.lastPathComponent, "alpha.json")
            requested.fulfill()
            throw TestError.download
        }
        let spy = SyncSpy()
        let sync = ICloudSyncCoordinator(adapter: adapter, gateway: spy, isEnabled: true, retryDelays: [])
        await sync.syncNow()
        await fulfillment(of: [requested], timeout: 1)
        guard case .failed(let message) = sync.status else { return XCTFail("Expected a pending download") }
        XCTAssertTrue(message.contains("iCloud"))
        XCTAssertNil(sync.lastSyncedAt)
        XCTAssertEqual(spy.exports, 0)
        XCTAssertTrue(spy.inputs.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: placeholder.path))
        XCTAssertEqual(try Data(contentsOf: meta), Data("{}".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("preferences.json").path))
    }

    func testIncompleteRetriesAreBoundedAndNeverReachBridgeOrWrite() async throws {
        let spy = SyncSpy()
        spy.remote = .incomplete(pendingFiles: ["bindings/a.json"])
        let sync = ICloudSyncCoordinator(
            adapter: spy, gateway: spy, isEnabled: true, retryDelays: [.milliseconds(5), .milliseconds(5)]
        )
        await sync.syncNow()
        try await waitUntil { spy.reads == 3 }
        try await Task.sleep(for: .milliseconds(35))
        XCTAssertEqual(spy.reads, 3)
        XCTAssertEqual(spy.exports, 0)
        XCTAssertTrue(spy.inputs.isEmpty)
        XCTAssertTrue(spy.writes.isEmpty)
        XCTAssertNil(sync.lastAppliedDigest)
    }

    func testUnavailableAndDisabledNeverTouchPortableState() async throws {
        let spy = SyncSpy()
        spy.availability = .failure(.iCloudDriveDisabled)
        let sync = ICloudSyncCoordinator(adapter: spy, gateway: spy)
        await sync.syncNow()
        XCTAssertEqual(sync.status, .disabled)
        XCTAssertEqual(spy.checks, 0)
        sync.isEnabled = true
        await sync.syncNow()
        XCTAssertEqual(sync.status, .unavailable(reason: .iCloudDriveDisabled))
        XCTAssertEqual(spy.reads, 0)
        spy.availability = .success(try temporaryRoot())
        spy.remote = .unavailable(reason: .permissionDenied)
        await sync.syncNow()
        XCTAssertEqual(sync.status, .unavailable(reason: .permissionDenied))
        XCTAssertEqual(spy.exports, 0)
        XCTAssertTrue(spy.inputs.isEmpty)
        XCTAssertTrue(spy.writes.isEmpty)
        XCTAssertNil(sync.lastSyncedAt)
    }

    func testEmptyPushesSnapshotAndRecordsDigestOnlyAfterWrite() async throws {
        let spy = SyncSpy()
        let sync = spy.coordinator()
        spy.failWrite = true
        await sync.syncNow()
        guard case .failed = sync.status else { return XCTFail("Expected write failure") }
        XCTAssertNil(sync.lastSyncedAt)
        XCTAssertNil(sync.lastAppliedDigest)
        XCTAssertTrue(spy.confirmations.isEmpty)
        spy.failWrite = false
        await sync.syncNow()
        XCTAssertTrue(spy.inputs.isEmpty)
        XCTAssertEqual(spy.writes.count, 1)
        XCTAssertEqual(spy.writes.first?.files, spy.snapshot.files)
        XCTAssertEqual(spy.writes.first?.deletions, [])
        XCTAssertEqual(spy.confirmations, ["merged-2"])
        XCTAssertEqual(sync.lastAppliedDigest, spy.snapshot.contentDigest)
        XCTAssertEqual(sync.status, .synced(at: try XCTUnwrap(sync.lastSyncedAt)))
    }

    func testFailedMergeWriteLeavesBaselineUnconfirmed() async {
        let spy = SyncSpy()
        spy.remote = .ready(files: ["preferences.json": Data("[]".utf8)], remoteToken: "tok-1")
        spy.failWrite = true
        let sync = spy.coordinator()
        await sync.syncNow()
        guard case .failed = sync.status else { return XCTFail("Expected write failure") }
        XCTAssertTrue(spy.confirmations.isEmpty)
        XCTAssertNil(sync.lastAppliedDigest)
        XCTAssertNil(sync.lastSyncedAt)
    }

    func testRemoteConflictRetriesMergeOnceAndConfirmsOnlyAfterSucceededWrite() async throws {
        let spy = SyncSpy()
        let firstRemote = ["manifest-meta.json": Data("{\"rev\":1}".utf8), "preferences.json": Data("{}".utf8)]
        let secondRemote = ["manifest-meta.json": Data("{\"rev\":2}".utf8), "preferences.json": Data("{\"a\":1}".utf8)]
        spy.queuedRemotes = [
            .ready(files: firstRemote, remoteToken: "tok-1"),
            .ready(files: secondRemote, remoteToken: "tok-2"),
        ]
        spy.queuedOutcomes = [
            PortableSyncReconcileOutcome(
                changed: true,
                mergedContentDigest: "digest-1",
                revision: 5,
                mergedFiles: ["manifest-meta.json": Data("{\"rev\":5}".utf8), "preferences.json": Data("{\"m\":1}".utf8)],
                deletedRelativePaths: [],
                summary: ""
            ),
            PortableSyncReconcileOutcome(
                changed: true,
                mergedContentDigest: "digest-2",
                revision: 6,
                mergedFiles: ["manifest-meta.json": Data("{\"rev\":6}".utf8), "preferences.json": Data("{\"m\":2}".utf8)],
                deletedRelativePaths: [],
                summary: ""
            ),
        ]
        spy.writeErrors = [ICloudDriveAdapterError.remoteConflict]

        let sync = spy.coordinator()
        await sync.syncNow()

        XCTAssertEqual(spy.reads, 2)
        XCTAssertEqual(spy.inputs, [firstRemote, secondRemote])
        XCTAssertEqual(spy.expectedRemoteTokens, ["tok-1", "tok-2"])
        XCTAssertEqual(spy.writes.count, 1)
        XCTAssertEqual(spy.confirmations, ["digest-2-6"])
        XCTAssertEqual(sync.lastAppliedDigest, "digest-2")
        XCTAssertEqual(sync.status, .synced(at: try XCTUnwrap(sync.lastSyncedAt)))
    }

    func testPersistentRemoteConflictFailsWithoutConfirming() async {
        let spy = SyncSpy()
        let remote = ["manifest-meta.json": Data("{\"rev\":1}".utf8), "preferences.json": Data("{}".utf8)]
        spy.remote = .ready(files: remote, remoteToken: "tok-stale")
        spy.outcome = PortableSyncReconcileOutcome(
            changed: true,
            mergedContentDigest: "digest-conflict",
            revision: 5,
            mergedFiles: ["manifest-meta.json": Data("{\"rev\":5}".utf8), "preferences.json": Data("{\"updated\":true}".utf8)],
            deletedRelativePaths: [],
            summary: ""
        )
        spy.writeErrors = [ICloudDriveAdapterError.remoteConflict, ICloudDriveAdapterError.remoteConflict]

        let sync = spy.coordinator()
        await sync.syncNow()

        guard case .failed = sync.status else { return XCTFail("Expected failed status after retry exhaustion") }
        XCTAssertEqual(spy.reads, 2)
        XCTAssertEqual(spy.expectedRemoteTokens, ["tok-stale", "tok-stale"])
        XCTAssertTrue(spy.confirmations.isEmpty)
        XCTAssertNil(sync.lastAppliedDigest)
        XCTAssertNil(sync.lastSyncedAt)
    }

    func testReadyOnlyWritesDifferingBytesAndExplicitDeletions() async throws {
        let spy = SyncSpy()
        let remote = ["preferences.json": Data("{}".utf8), "manifest-meta.json": Data("{}".utf8),
                      "sources/old.json": Data("{}".utf8), "sources/keep.json": Data("{}".utf8)]
        spy.remote = .ready(files: remote, remoteToken: "tok-initial")
        let merged = ["preferences.json": Data("[]".utf8), "manifest-meta.json": Data("{}".utf8)]
        spy.outcome = PortableSyncReconcileOutcome(
            changed: false, mergedContentDigest: "merged", revision: 4, mergedFiles: merged,
            deletedRelativePaths: ["sources/old.json"], summary: ""
        )
        let watcher = AuthorityStateWatcher()
        let sync = spy.coordinator(watcher: watcher)
        await sync.syncNow()
        XCTAssertEqual(spy.inputs, [remote])
        XCTAssertEqual(spy.writes.first?.files, ["preferences.json": Data("[]".utf8)])
        XCTAssertEqual(spy.writes.first?.deletions, ["sources/old.json"])
        XCTAssertEqual(spy.expectedRemoteTokens, ["tok-initial"])
        XCTAssertEqual(spy.confirmations, ["merged-4"])
        XCTAssertEqual(sync.lastAppliedDigest, "merged")
        XCTAssertTrue(watcher.consumeSuppressedChangeIfMatching(currentDigest: "merged"))
        XCTAssertFalse(watcher.consumeSuppressedChangeIfMatching(currentDigest: "merged"))
        spy.remote = .ready(files: merged, remoteToken: "tok-after")
        await sync.syncNow()
        XCTAssertEqual(spy.confirmations, ["merged-4", "merged-4"])
        XCTAssertEqual(spy.writes.count, 1)
    }

    func testDesktopWatcherSuppressesSelfWriteAndPreservesConcurrentCLIMutation() async throws {
        let root = try temporaryRoot()
        let watcher = AuthorityStateWatcher(
            stateRootURL: root, debounceInterval: .milliseconds(5), pollInterval: .milliseconds(10)
        )
        let spy = SyncSpy()
        let sync = spy.coordinator(watcher: watcher)
        var refreshes = 0
        watcher.start {
            refreshes += 1
            watcher.recordCurrentFingerprint()
        }
        defer { watcher.stop() }
        spy.remote = .ready(files: spy.outcome.mergedFiles, remoteToken: nil)
        spy.onApply = {
            try Data("{}".utf8).write(to: root.appendingPathComponent("desktop.json"), options: .atomic)
            try await self.waitUntil { refreshes == 1 }
        }
        await sync.syncNow()
        try await waitUntil { spy.exports == 1 && !watcher.hasExpectedSyncMutation }
        XCTAssertEqual(spy.inputs.count, 1)
        XCTAssertTrue(spy.writes.isEmpty)

        spy.onApply = {
            try Data("[]".utf8).write(to: root.appendingPathComponent("manifest.json"), options: .atomic)
            spy.snapshot = PortableSyncSnapshotPayload(contentDigest: "cli", revision: 3, files: [:])
            try await self.waitUntil { refreshes == 2 }
        }
        await sync.syncNow()
        try await waitUntil { spy.inputs.count == 3 }
        XCTAssertEqual(spy.exports, 2)
        XCTAssertEqual(spy.maxActive, 1)
    }

    func testConcurrentSyncRequestsJoinOneRunAndLocalBurstQueuesOneFollowUp() async throws {
        let spy = SyncSpy()
        let sync = spy.coordinator()
        spy.holdRead = true
        let first = Task { await sync.syncNow() }
        try await waitUntil { spy.reads == 1 }
        let second = Task { await sync.syncNow() }
        for _ in 0..<10 { sync.notifyLocalAuthorityChanged() }
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(spy.reads, 1)
        spy.holdRead = false
        await first.value
        await second.value
        try await waitUntil { spy.writes.count == 2 }
        XCTAssertEqual(spy.reads, 2)
        XCTAssertEqual(spy.maxActive, 1)
    }

    func testDisableDuringReadPreventsApplyAndPush() async throws {
        let spy = SyncSpy()
        let sync = spy.coordinator()
        spy.holdRead = true
        let run = Task { await sync.syncNow() }
        try await waitUntil { spy.reads == 1 }
        sync.isEnabled = false
        spy.holdRead = false
        await run.value
        XCTAssertEqual(sync.status, .disabled)
        XCTAssertEqual(spy.exports, 0)
        XCTAssertTrue(spy.writes.isEmpty)
    }

    func testCoordinatedSplitFileRoundTripReplaceAndDelete() async throws {
        let root = try temporaryRoot()
        let disabled = ICloudDriveFileAdapter(rootURL: root, hasUbiquityIdentity: { false })
        let offline = try await disabled.readBundle()
        XCTAssertEqual(offline, .unavailable(reason: .iCloudDriveDisabled))
        let adapter = ICloudDriveFileAdapter(rootURL: root, hasUbiquityIdentity: { true })
        let empty = try await adapter.readBundle()
        XCTAssertEqual(empty, .empty)
        var files = ["manifest-meta.json": Data(#"{"schemaVersion":2}"#.utf8), "sources/a.json": Data("{}".utf8),
                     "virtual-groups.json": Data(#"{"virtualGroups":{},"groupOwnershipBySyncId":{},"deletedVirtualGroups":{}}"#.utf8),
                     "bindings/a.json": Data("{}".utf8), "tombstones.json": Data("[]".utf8)]
        try await adapter.writeBundle(files: files, deletedRelativePaths: [], expectedRemoteToken: nil)
        let expectedToken = ICloudDriveFileAdapter.remoteToken(for: files["manifest-meta.json"])
        let initial = try await adapter.readBundle()
        XCTAssertEqual(initial, .ready(files: files, remoteToken: expectedToken))
        files["sources/a.json"] = Data("{\"v\":2}".utf8)
        files["bindings/a.json"] = nil
        try await adapter.writeBundle(files: files, deletedRelativePaths: ["bindings/a.json"], expectedRemoteToken: expectedToken)
        let updated = try await adapter.readBundle()
        XCTAssertEqual(updated, .ready(files: files, remoteToken: expectedToken))
        do {
            try await adapter.writeBundle(files: [:], deletedRelativePaths: ["virtual-groups.json"], expectedRemoteToken: expectedToken)
            XCTFail("Removed a required file from v2")
        } catch ICloudDriveAdapterError.incompleteBundle {}
        try await adapter.writeBundle(files: [:], deletedRelativePaths: Array(files.keys), expectedRemoteToken: expectedToken)
        let cleared = try await adapter.readBundle()
        XCTAssertEqual(cleared, .empty)
    }

    func testICloudAdapterEnforcesOptimisticConcurrencyAndWritesManifestMetaLast() async throws {
        let root = try temporaryRoot()
        let recordedOps = ThreadSafeOperationsLog()
        let adapter = ICloudDriveFileAdapter(
            rootURL: root,
            hasUbiquityIdentity: { true },
            onWriteOperation: { op in recordedOps.append(op) }
        )

        // Seed a legacy directory as written by a v1 client.
        let v1Manifest = Data(#"{"schemaVersion":1,"revision":1}"#.utf8)
        for folder in ["sources", "bindings"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: false)
        }
        try Data(#"{"id":"a"}"#.utf8).write(to: root.appendingPathComponent("sources/a.json"))
        try Data("{}".utf8).write(to: root.appendingPathComponent("bindings/a.json"))
        try v1Manifest.write(to: root.appendingPathComponent("manifest-meta.json"))

        guard case .ready(_, let token1) = try await adapter.readBundle() else {
            return XCTFail("Expected ready bundle")
        }
        XCTAssertEqual(token1, ICloudDriveFileAdapter.remoteToken(for: v1Manifest))

        // Stale token must throw remoteConflict without mutating on-disk files.
        do {
            try await adapter.writeBundle(
                files: [
                    "manifest-meta.json": Data("{\"revision\":99}".utf8),
                    "sources/a.json": Data("{\"id\":\"stale\"}".utf8),
                ],
                deletedRelativePaths: [],
                expectedRemoteToken: "stale-token"
            )
            XCTFail("Expected remoteConflict")
        } catch let error as ICloudDriveAdapterError {
            XCTAssertEqual(error, .remoteConflict)
        }
        XCTAssertEqual(
            try Data(contentsOf: root.appendingPathComponent("sources/a.json")),
            Data("{\"id\":\"a\"}".utf8)
        )

        // Matching token succeeds, writes entities first, deletes removed entities, and commits manifest-meta.json last.
        recordedOps.clear()
        let v2Manifest = Data(#"{"schemaVersion":2,"revision":2}"#.utf8)
        let groups = Data(#"{"virtualGroups":{},"groupOwnershipBySyncId":{},"deletedVirtualGroups":{}}"#.utf8)
        try await adapter.writeBundle(
            files: [
                "manifest-meta.json": v2Manifest,
                "virtual-groups.json": groups,
                "sources/b.json": Data("{\"id\":\"b\"}".utf8),
                "preferences.json": Data("{\"v\":2}".utf8),
            ],
            deletedRelativePaths: ["bindings/a.json"],
            expectedRemoteToken: token1
        )
        let secondOps = recordedOps.snapshot()
        XCTAssertEqual(secondOps.last, "manifest-meta.json")
        let deleteIndex = try XCTUnwrap(secondOps.firstIndex(of: "delete:bindings/a.json"))
        let entityIndex = try XCTUnwrap(secondOps.firstIndex(of: "sources/b.json"))
        let manifestIndex = try XCTUnwrap(secondOps.firstIndex(of: "manifest-meta.json"))
        XCTAssertLessThan(try XCTUnwrap(secondOps.firstIndex(of: "virtual-groups.json")), manifestIndex)
        XCTAssertLessThan(entityIndex, deleteIndex)
        XCTAssertLessThan(deleteIndex, manifestIndex)

        guard case .ready(let updatedFiles, let token2) = try await adapter.readBundle() else {
            return XCTFail("Expected updated ready bundle")
        }
        XCTAssertEqual(updatedFiles["virtual-groups.json"], groups)
        XCTAssertNotEqual(token1, token2)
        XCTAssertEqual(token2, ICloudDriveFileAdapter.remoteToken(for: v2Manifest))
    }

    func testGroupFileRequiredForV2AndFutureVersionsCannotBeOverwritten() async throws {
        let root = try temporaryRoot()
        let adapter = ICloudDriveFileAdapter(rootURL: root, hasUbiquityIdentity: { true })
        let meta = root.appendingPathComponent("manifest-meta.json")
        let v2 = Data(#"{"schemaVersion":2}"#.utf8)
        try v2.write(to: meta)
        let pending = try await adapter.readBundle()
        XCTAssertEqual(pending, .incomplete(pendingFiles: ["virtual-groups.json"]))
        let v3 = Data(#"{"schemaVersion":3}"#.utf8)
        try v3.write(to: meta)
        do {
            _ = try await adapter.readBundle()
            XCTFail("Read a future schema")
        } catch ICloudDriveAdapterError.unsupportedSchema(3) {}
        do {
            try await adapter.writeBundle(
                files: ["manifest-meta.json": v2, "virtual-groups.json": Data("{}".utf8)],
                deletedRelativePaths: [], expectedRemoteToken: ICloudDriveFileAdapter.remoteToken(for: v3)
            )
            XCTFail("Overwrote a future schema")
        } catch ICloudDriveAdapterError.unsupportedSchema(3) {}
        XCTAssertEqual(try Data(contentsOf: meta), v3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("virtual-groups.json").path))
    }

    func testRejectsTraversalUnexpectedFilesAndSymlinksBeforeMutation() async throws {
        let root = try temporaryRoot()
        let outside = try temporaryRoot()
        let adapter = ICloudDriveFileAdapter(rootURL: root, hasUbiquityIdentity: { true })
        for path in ["../a.json", "/a.json", "sources/../a.json", "sources/a.txt", "lock.json", "sources//a.json"] {
            do {
                try await adapter.writeBundle(files: [path: Data()], deletedRelativePaths: [])
                XCTFail("Accepted invalid path \(path)")
            } catch {}
        }
        do {
            try await adapter.writeBundle(files: [:], deletedRelativePaths: ["../outside.json"])
            XCTFail("Accepted traversal in deletions")
        } catch {}
        let victim = outside.appendingPathComponent("a.json")
        try Data("untouched".utf8).write(to: victim)
        for (path, destination, target) in [("sources", outside, "sources/a.json"), ("preferences.json", victim, "preferences.json")] {
            let link = root.appendingPathComponent(path)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: destination)
            do {
                _ = try await adapter.readBundle()
                XCTFail("Read a symlink")
            } catch {}
            do {
                try await adapter.writeBundle(files: [target: Data()], deletedRelativePaths: [])
                XCTFail("Wrote through a symlink")
            } catch {}
            do {
                try await adapter.writeBundle(files: [:], deletedRelativePaths: [target])
                XCTFail("Deleted through a symlink")
            } catch {}
            XCTAssertEqual(try Data(contentsOf: victim), Data("untouched".utf8))
            try FileManager.default.removeItem(at: link)
        }
    }
}

private enum TestError: Error {
    case timeout, download, write
}

@MainActor
private final class SyncSpy: ICloudDriveStorageAdapter, PortableSyncBridgeGateway {
    var availability: Result<URL, ICloudUnavailableReason> = .success(FileManager.default.temporaryDirectory)
    var remote: ICloudRemoteBundleReadResult = .empty
    var queuedRemotes: [ICloudRemoteBundleReadResult] = []
    var snapshot = PortableSyncSnapshotPayload(
        contentDigest: "merged", revision: 2, files: ["preferences.json": Data("{}".utf8)]
    )
    var outcome = PortableSyncReconcileOutcome(
        changed: true, mergedContentDigest: "merged", revision: 4, mergedFiles: ["preferences.json": Data("{}".utf8)],
        deletedRelativePaths: [], summary: ""
    )
    var queuedOutcomes: [PortableSyncReconcileOutcome] = []
    var checks = 0
    var reads = 0
    var exports = 0
    var inputs: [[String: Data]] = []
    var writes: [(files: [String: Data], deletions: [String])] = []
    var expectedRemoteTokens: [String?] = []
    var active = 0
    var maxActive = 0
    var holdRead = false
    var failWrite = false
    var writeErrors: [Error] = []
    var onApply: (() async throws -> Void)?

    func coordinator(watcher: AuthorityStateWatcher = AuthorityStateWatcher()) -> ICloudSyncCoordinator {
        ICloudSyncCoordinator(adapter: self, gateway: self, watcher: watcher, isEnabled: true, debounceInterval: .milliseconds(5))
    }

    func checkAvailability() async -> Result<URL, ICloudUnavailableReason> {
        checks += 1
        return availability
    }

    func readBundle() async throws -> ICloudRemoteBundleReadResult {
        reads += 1
        active += 1
        maxActive = max(active, maxActive)
        defer { active -= 1 }
        while holdRead { try await Task.sleep(for: .milliseconds(1)) }
        if !queuedRemotes.isEmpty {
            return queuedRemotes.removeFirst()
        }
        return remote
    }

    func writeBundle(
        files: [String: Data],
        deletedRelativePaths: [String],
        expectedRemoteToken: String?
    ) async throws {
        expectedRemoteTokens.append(expectedRemoteToken)
        if !writeErrors.isEmpty {
            throw writeErrors.removeFirst()
        }
        if failWrite { throw TestError.write }
        writes.append((files, deletedRelativePaths))
    }

    func exportPortableState() async throws -> PortableSyncSnapshotPayload {
        exports += 1
        return snapshot
    }

    var confirmations: [String] = []

    func confirmSyncCommit(expectedDigest: String, revision: Int) async throws {
        confirmations.append(expectedDigest + "-" + String(revision))
    }

    func reconcileRemoteBundle(files: [String: Data]) async throws -> PortableSyncReconcileOutcome {
        inputs.append(files)
        let apply = onApply
        onApply = nil
        try await apply?()
        if !queuedOutcomes.isEmpty {
            return queuedOutcomes.removeFirst()
        }
        return outcome
    }
}

private final class ThreadSafeOperationsLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []

    func append(_ entry: String) {
        lock.lock()
        entries.append(entry)
        lock.unlock()
    }

    func clear() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
    }

    func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }
}
