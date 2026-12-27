import Foundation
import XCTest

@testable import SkillFlowDesktop

@MainActor
final class ExternalStateSyncAndHomeUpdateTests: XCTestCase {
    func testAuthorityStateWatcherDetectsExternalManifestChange() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("skillflow-watcher-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let manifestURL = tempDir.appendingPathComponent("manifest.json")
        try Data("{\"v\":1}".utf8).write(to: manifestURL)

        let watcher = AuthorityStateWatcher(
            stateRootURL: tempDir,
            debounceInterval: .milliseconds(50),
            pollInterval: .milliseconds(150)
        )
        let expectation = XCTestExpectation(description: "Watcher fires on external manifest write")
        expectation.assertForOverFulfill = false
        watcher.start {
            expectation.fulfill()
        }
        defer { watcher.stop() }

        XCTAssertFalse(watcher.hasExternalChange())

        try Data("{\"v\":2,\"extra\":true}".utf8).write(to: manifestURL, options: .atomic)
        XCTAssertTrue(watcher.hasExternalChange())
        await fulfillment(of: [expectation], timeout: 2.0)

        watcher.recordCurrentFingerprint()
        XCTAssertFalse(watcher.hasExternalChange())
    }

    func testAuthorityStateWatcherReadFingerprintRunsOffMainActor() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("skillflow-watcher-bg-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let manifestURL = tempDir.appendingPathComponent("manifest.json")
        try Data("{\"v\":1}".utf8).write(to: manifestURL)

        let (wasMainThread, fingerprint) = await Task.detached { @Sendable in
            ExternalStateSyncAndHomeUpdateTests.readFingerprintOffMainActor(at: tempDir)
        }.value

        XCTAssertFalse(wasMainThread)
        XCTAssertTrue(fingerprint.manifest.exists)
        XCTAssertEqual(fingerprint.manifest.size, 7)
        XCTAssertFalse(fingerprint.lock.exists)
    }

    private nonisolated static func readFingerprintOffMainActor(
        at url: URL
    ) -> (Bool, AuthorityStateWatcher.Fingerprint) {
        (Thread.isMainThread, AuthorityStateWatcher.readFingerprint(at: url))
    }

    func testUpdateSourceDoesNotBlockOnCheckUpdatesAndSetsUpdatingStateImmediately() async throws {
        let spy = HomeUpdateTransportSpy()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: spy,
            commandFacade: spy
        )
        await model.bootstrap()
        XCTAssertEqual(model.sourceIds, ["alpha"])
        XCTAssertFalse(model.isUpdatingAnyGroup)

        let updateTask = Task { @MainActor in
            await model.updateSource("alpha")
        }
        await spy.waitForUpdateStart()

        XCTAssertEqual(spy.checkUpdatesCallCount, 0, "Update action must not block on a redundant checkUpdates round-trip")
        XCTAssertTrue(model.isUpdatingAnyGroup)

        spy.finishUpdate()
        await updateTask.value
        XCTAssertFalse(model.isUpdatingAnyGroup)
    }

    func testRefreshFromExternalStateChangeLoadsCliAddedGroup() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("skillflow-ext-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let manifestURL = tempDir.appendingPathComponent("manifest.json")
        try Data("{\"sources\":[\"alpha\"]}".utf8).write(to: manifestURL)

        let watcher = AuthorityStateWatcher(stateRootURL: tempDir, debounceInterval: .milliseconds(50))
        let spy = HomeUpdateTransportSpy()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: spy,
            commandFacade: spy,
            externalStateWatcher: watcher
        )
        await model.bootstrap()
        defer { watcher.stop() }
        XCTAssertEqual(model.sourceIds, ["alpha"])

        // No disk change -> should not issue redundant list request
        await model.refreshFromExternalStateChangeIfNeeded()
        XCTAssertEqual(spy.listCallCount, 0)

        // Simulate CLI adding a new group and mutating manifest.json
        spy.listedSourceIds = ["alpha", "cli-added"]
        try Data("{\"sources\":[\"alpha\",\"cli-added\"]}".utf8).write(to: manifestURL)

        await model.refreshFromExternalStateChangeIfNeeded()
        XCTAssertEqual(spy.listCallCount, 1)
        XCTAssertEqual(model.sourceIds, ["alpha", "cli-added"])

        // Subsequent foreground check with no further disk change is a no-op
        await model.refreshFromExternalStateChangeIfNeeded()
        XCTAssertEqual(spy.listCallCount, 1)
    }
}

@MainActor
private final class HomeUpdateTransportSpy: DesktopQueryTransporting, DesktopCommandTransporting, @unchecked Sendable {
    var listedSourceIds: [String] = ["alpha"]
    private(set) var listCallCount = 0
    private(set) var checkUpdatesCallCount = 0

    private var updateStartedContinuation: CheckedContinuation<Void, Never>?
    private var updateFinishContinuation: CheckedContinuation<Void, Never>?
    private var didStartUpdate = false

    func waitForUpdateStart() async {
        if didStartUpdate { return }
        await withCheckedContinuation { continuation in
            updateStartedContinuation = continuation
        }
    }

    func finishUpdate() {
        updateFinishContinuation?.resume()
        updateFinishContinuation = nil
    }

    func bootstrap() async throws -> BridgeResponse {
        Self.makeWorkspaceResponse(command: .bootstrap, sourceIds: listedSourceIds)
    }

    func list() async throws -> BridgeResponse {
        listCallCount += 1
        return Self.makeWorkspaceResponse(command: .list, sourceIds: listedSourceIds)
    }

    func checkUpdates(sourceIds: [String]?, projectIds: [String]?, forceScan: Bool) async throws -> BridgeResponse {
        checkUpdatesCallCount += 1
        return BridgeResponse(protocolVersion: "1.0", requestId: nil, command: .checkUpdates, ok: true, data: AnyCodable(["items": []]), warnings: [], errors: [])
    }

    func updateSources(_ sourceIds: [String]?, onProgress: UpdateProgressHandler?) async throws -> BridgeResponse {
        didStartUpdate = true
        updateStartedContinuation?.resume()
        updateStartedContinuation = nil
        await withCheckedContinuation { continuation in
            updateFinishContinuation = continuation
        }
        return BridgeResponse(
            protocolVersion: "1.0",
            requestId: nil,
            command: .update,
            ok: true,
            data: AnyCodable([
                "updated": (sourceIds ?? listedSourceIds).map { ["sourceId": $0, "changed": false] },
                "workspace": Self.workspacePayload(sourceIds: listedSourceIds),
            ]),
            warnings: [],
            errors: []
        )
    }

    private static func makeWorkspaceResponse(command: BridgeCommand, sourceIds: [String]) -> BridgeResponse {
        BridgeResponse(
            protocolVersion: "1.0",
            requestId: nil,
            command: command,
            ok: true,
            data: AnyCodable(workspacePayload(sourceIds: sourceIds)),
            warnings: [],
            errors: []
        )
    }

    private static func workspacePayload(sourceIds: [String]) -> [String: Any] {
        [
            "availableTargets": ["claude-code"],
            "summaries": sourceIds.map { id -> [String: Any] in
                [
                    "source": [
                        "id": id,
                        "displayName": id,
                        "originalDisplayName": id,
                        "kind": "local",
                        "locator": "/tmp/\(id)",
                        "addedAt": "2026-01-01T00:00:00.000Z",
                    ],
                    "leafs": [],
                    "bindings": [
                        "selectedLeafIds": [],
                        "resolvedSelectedLeafCount": 0,
                        "targets": ["claude-code": ["enabled": true, "leafIds": []]],
                    ],
                    "activeTargetCount": 1,
                    "health": "HEALTHY",
                ]
            },
            "initialDrafts": [:],
            "projectDrafts": [:],
            "pinnedSourceIds": [],
            "recentProjects": [],
            "selectedProjectScope": ["kind": "global"],
            "customTargets": [],
            "agentDisplayOrder": [],
        ]
    }
}
