import CryptoKit
import Foundation
import XCTest

@testable import SkillFlowDesktop

@MainActor
final class DesktopAppUpdaterTests: XCTestCase {
    func testSourceBuildDoesNotContactReleaseFeed() async {
        let feed = TestReleaseFeed(latest: .success(makeRelease(version: "2.0.0")))
        let updater = makeUpdater(version: "dev", feed: feed)

        await updater.check(trigger: .manual)

        XCTAssertEqual(updater.snapshot.phase, .sourceBuild)
        XCTAssertEqual(feed.latestCalls, 0)
    }

    func testManualCheckFindsReleaseWithoutDownloadingByDefault() async {
        let release = makeRelease(version: "2.0.0", notes: "## Features\n- New updater")
        let feed = TestReleaseFeed(latest: .success(release), history: .success([release]))
        let downloader = TestArchiveDownloader()
        let updater = makeUpdater(feed: feed, downloader: downloader)

        await updater.check(trigger: .manual)

        XCTAssertEqual(updater.snapshot.phase, .available(release: release, installability: .automatic))
        XCTAssertEqual(updater.snapshot.releaseNotes, "## Features\n- New updater")
        XCTAssertEqual(downloader.calls, 0)
        XCTAssertEqual(feed.historyCalls, 1)
    }

    func testStartupCooldownSkipsNetworkAndSettingsFreshnessSkipsRecentUpToDate() async {
        let now = Date(timeIntervalSince1970: 10_000)
        let feed = TestReleaseFeed(latest: .success(makeRelease(version: "1.0.0")))
        let store = TestUpdateStore(lastCheckedAt: now.addingTimeInterval(-60))
        let updater = makeUpdater(feed: feed, store: store, now: now)

        await updater.check(trigger: .startup)
        XCTAssertEqual(feed.latestCalls, 0)

        store.lastCheckedAt = now.addingTimeInterval(-301)
        await updater.check(trigger: .manual)
        XCTAssertEqual(updater.snapshot.phase, .upToDate(checkedAt: now))
        await updater.check(trigger: .settingsOpened)
        XCTAssertEqual(feed.latestCalls, 1)
    }

    func testCheckReportsNewerLocalBuildWithoutFetchingHistory() async {
        let release = makeRelease(version: "1.0.0")
        let feed = TestReleaseFeed(latest: .success(release), history: .success([release]))
        let updater = makeUpdater(version: "2.0.0", feed: feed)

        await updater.check(trigger: .manual)

        XCTAssertEqual(updater.snapshot.phase, .newerLocalBuild(latestVersion: "1.0.0", releaseURL: release.releaseURL))
        XCTAssertEqual(feed.historyCalls, 0)
    }

    func testBootstrapDiscardsStalePendingAndRestoresVerifiedPendingAsynchronously() async throws {
        let staleStore = TestUpdateStore()
        let staleURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        FileManager.default.createFile(atPath: staleURL.path, contents: Data())
        staleStore.pendingUpdate = PendingUpdate(release: makeRelease(version: "1.0.0"), stagedBundleURL: staleURL)
        let staleUpdater = makeUpdater(store: staleStore)
        await staleUpdater.bootstrap()
        XCTAssertNil(staleStore.pendingUpdate)

        let validStore = TestUpdateStore()
        let validURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        FileManager.default.createFile(atPath: validURL.path, contents: Data())
        defer {
            try? FileManager.default.removeItem(at: staleURL)
            try? FileManager.default.removeItem(at: validURL)
        }
        let release = makeRelease(version: "2.0.0")
        validStore.pendingUpdate = PendingUpdate(release: release, stagedBundleURL: validURL)
        let updater = makeUpdater(store: validStore)

        await updater.bootstrap()

        XCTAssertEqual(updater.snapshot.phase, .readyToInstall(release: release, installability: .automatic, gate: .ready))
    }

    func testQuitTimeInstallUsesVerifiedAutomaticUpdateWithoutRelaunch() async {
        let platform = TestBundlePlatform()
        let updater = makeUpdater(platform: platform)
        await updater.check(trigger: .manual)
        await updater.download()

        XCTAssertTrue(updater.installOnQuitIfReady())
        XCTAssertEqual(platform.quitInstallCalls, 1)
    }

    func testAutoDownloadTransitionsThroughPreparationAndPersistsReadyUpdate() async {
        let release = makeRelease(version: "2.0.0")
        let feed = TestReleaseFeed(latest: .success(release), history: .success([release]))
        let store = TestUpdateStore(preferences: .init(mode: .checkAndDownload))
        let platform = TestBundlePlatform()
        let downloader = TestArchiveDownloader()
        let updater = makeUpdater(feed: feed, downloader: downloader, platform: platform, store: store)

        await updater.check(trigger: .manual)

        XCTAssertEqual(updater.snapshot.phase, .readyToInstall(release: release, installability: .automatic, gate: .ready))
        XCTAssertEqual(downloader.calls, 1)
        XCTAssertEqual(store.pendingUpdate?.release, release)
        XCTAssertTrue(platform.steps.contains(.verifyingSignature))
    }

    func testManualModeSkipsAutomaticChecksAndDoesNotAutoDownloadOnManualCheck() async {
        let release = makeRelease(version: "2.0.0")
        let feed = TestReleaseFeed(latest: .success(release), history: .success([release]))
        let store = TestUpdateStore(preferences: .init(mode: .manual))
        let downloader = TestArchiveDownloader()
        let updater = makeUpdater(feed: feed, downloader: downloader, store: store)

        await updater.check(trigger: .startup)
        await updater.check(trigger: .settingsOpened)
        XCTAssertEqual(feed.latestCalls, 0)
        XCTAssertEqual(updater.snapshot.phase, .idle)

        await updater.check(trigger: .manual)
        XCTAssertEqual(feed.latestCalls, 1)
        XCTAssertEqual(downloader.calls, 0)
        XCTAssertEqual(updater.snapshot.phase, .available(release: release, installability: .automatic))
    }

    func testUpdatePreferencesDecodesCurrentModeAndLegacyBooleanPayloads() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for mode in UpdateAutomationMode.allCases {
            let encoded = try encoder.encode(UpdatePreferences(mode: mode))
            let decoded = try decoder.decode(UpdatePreferences.self, from: encoded)
            XCTAssertEqual(decoded.mode, mode)
        }

        let legacyCases: [(String, UpdateAutomationMode)] = [
            (#"{"autoCheck":false,"autoDownload":false}"#, .manual),
            (#"{"autoCheck":false,"autoDownload":true}"#, .manual),
            (#"{"autoCheck":true,"autoDownload":false}"#, .checkAndNotify),
            (#"{"autoCheck":true,"autoDownload":true}"#, .checkAndDownload),
        ]
        for (json, expectedMode) in legacyCases {
            let decoded = try decoder.decode(UpdatePreferences.self, from: Data(json.utf8))
            XCTAssertEqual(decoded.mode, expectedMode)
        }
    }

    func testFailedBackgroundCheckDoesNotShowHeaderIndicator() async {
        let feed = TestReleaseFeed(latest: .failure(TestError.failed))
        let updater = makeUpdater(feed: feed)

        await updater.check(trigger: .startup)

        guard case let .failed(failure) = updater.snapshot.phase else {
            return XCTFail("Expected a failed check")
        }
        XCTAssertTrue(failure.isBackgroundCheck)
        XCTAssertFalse(updater.snapshot.showsHeaderIndicator)
    }

    func testProtectedOperationCanQueueAndCancelRestart() async {
        let release = makeRelease(version: "2.0.0")
        let platform = TestBundlePlatform()
        let activity = ActivityBox(value: true)
        let updater = makeUpdater(platform: platform, isProtectedOperationActive: { activity.value })
        await updater.check(trigger: .manual)
        await updater.download()

        await updater.install(mode: .whenIdle)
        XCTAssertEqual(updater.snapshot.phase, .readyToInstall(release: release, installability: .automatic, gate: .waitingForIdle))
        updater.cancelPendingRestart()
        XCTAssertEqual(updater.snapshot.phase, .readyToInstall(release: release, installability: .automatic, gate: .blockedByOperation))

        await updater.install(mode: .whenIdle)
        activity.value = false
        updater.notifyProtectedOperationStateChanged()
        try? await Task.sleep(for: .milliseconds(10))
        XCTAssertEqual(platform.installCalls, 1)
    }

    func testAdminCancellationReturnsToReadyWithoutDeletingStagedUpdate() async {
        let release = makeRelease(version: "2.0.0")
        let platform = TestBundlePlatform(installError: .userCanceled, installability: .requiresAdmin)
        let updater = makeUpdater(platform: platform)
        await updater.check(trigger: .manual)
        await updater.download()

        await updater.install(mode: .now)

        XCTAssertEqual(updater.snapshot.phase, .readyToInstall(release: release, installability: .requiresAdmin, gate: .ready))
        XCTAssertNotNil(platform.stagedURL)
    }

    func testBadgeDismissalPersistsSeventyTwoHourQuietWindow() {
        let now = Date(timeIntervalSince1970: 10_000)
        let store = TestUpdateStore()
        let updater = makeUpdater(store: store, now: now)

        updater.setHeaderBadgeDismissed(true)

        XCTAssertEqual(store.quietUntil, now.addingTimeInterval(72 * 60 * 60))
        XCTAssertFalse(updater.snapshot.showsHeaderIndicator)
        updater.setHeaderBadgeDismissed(false)
        XCTAssertNil(store.quietUntil)
    }

    func testNotesAggregatorGroupsSectionsAndTagsVersions() {
        let releases = [
            makeRelease(version: "2.0.0", notes: "## Features\n- Faster startup"),
            makeRelease(version: "1.5.0", notes: "## Bug Fixes\n- Fixed restore")
        ]

        let notes = DesktopReleaseNotesAggregator().aggregate(releases: releases, currentVersion: "1.0.0")

        XCTAssertTrue(notes.contains("## Features"))
        XCTAssertTrue(notes.contains("[2.0.0] Faster startup"))
        XCTAssertTrue(notes.contains("[1.5.0] Fixed restore"))
    }

    func testDownloadRetriesFromDownloadFailure() async {
        let release = makeRelease(version: "2.0.0")
        let downloader = FailingOnceArchiveDownloader()
        let updater = makeUpdater(
            feed: TestReleaseFeed(latest: .success(release), history: .success([release])),
            downloader: downloader
        )

        await updater.check(trigger: .manual)
        await updater.download()
        XCTAssertEqual(updater.snapshot.failure?.stage, .download)

        await updater.download()

        XCTAssertEqual(updater.snapshot.phase, .readyToInstall(release: release, installability: .automatic, gate: .ready))
        XCTAssertEqual(downloader.calls, 2)
    }

    func testInstallRetriesFromInstallFailureWithExistingStagedBundle() async {
        let release = makeRelease(version: "2.0.0")
        let platform = TestBundlePlatform(installError: .replacementFailed)
        let updater = makeUpdater(platform: platform)

        await updater.check(trigger: .manual)
        await updater.download()
        await updater.install(mode: .now)
        XCTAssertEqual(updater.snapshot.failure?.stage, .install)

        platform.installError = nil
        await updater.install(mode: .now)

        XCTAssertEqual(updater.snapshot.phase, .restarting(version: release.version))
        XCTAssertEqual(platform.installCalls, 2)
    }

    func testDownloadRejectsArchiveReleaseWithoutChecksumURL() async {
        let release = makeRelease(version: "2.0.0", includeChecksum: false)
        let updater = makeUpdater(feed: TestReleaseFeed(latest: .success(release), history: .success([release])))

        await updater.check(trigger: .manual)
        await updater.download()

        guard case let .failed(failure) = updater.snapshot.phase else {
            return XCTFail("Expected checksum failure")
        }
        XCTAssertEqual(failure.stage, .download)
        XCTAssertEqual(failure.detailMessage, AppUpdatePreparationError.checksumUnavailable.localizedDescription)
    }

    func testDownloadChecksumMismatchDeletesCorruptedArchive() async throws {
        let stagingDir = FileManager.default.temporaryDirectory.appendingPathComponent("skillflow-checksum-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: stagingDir) }
        let release = makeRelease(version: "2.0.0")
        let platform = TestBundlePlatform(stagingDirectoryURL: stagingDir)
        let updater = makeUpdater(
            feed: TestReleaseFeed(latest: .success(release), history: .success([release])),
            platform: platform,
            checksumLoader: { _ in Data("0000000000000000000000000000000000000000000000000000000000000000  Skill-Flow-arm64.zip\n".utf8) }
        )

        await updater.check(trigger: .manual)
        await updater.download()

        guard case let .failed(failure) = updater.snapshot.phase else {
            return XCTFail("Expected checksum mismatch failure")
        }
        XCTAssertEqual(failure.stage, .download)
        XCTAssertEqual(failure.detailMessage, AppUpdatePreparationError.checksumMismatch.localizedDescription)
        let archivePath = stagingDir.appendingPathComponent("Skill-Flow-arm64.zip").path
        XCTAssertFalse(FileManager.default.fileExists(atPath: archivePath))
    }

    func testDownloadPublishesVerifyingChecksumStageBeforeVerificationCompletes() async {
        let release = makeRelease(version: "2.0.0")
        let observed = PhaseBox()
        let updaterBox = UpdaterBox()
        let updater = makeUpdater(
            feed: TestReleaseFeed(latest: .success(release), history: .success([release])),
            checksumLoader: { _ in
                let step = await MainActor.run { updaterBox.updater?.snapshot.preparationStep }
                observed.step = step
                return Data("\(Self.archiveSHA256)  Skill-Flow-arm64.zip\n".utf8)
            }
        )
        updaterBox.updater = updater

        await updater.check(trigger: .manual)
        await updater.download()

        XCTAssertEqual(observed.step, .verifyingChecksum)
        XCTAssertEqual(updater.snapshot.phase, .readyToInstall(release: release, installability: .automatic, gate: .ready))
    }

    func testInstallNowDoesNotInterruptNewlyActiveProtectedOperation() async {
        let release = makeRelease(version: "2.0.0")
        let platform = TestBundlePlatform()
        let activity = ActivityBox(value: false)
        let updater = makeUpdater(platform: platform, isProtectedOperationActive: { activity.value })

        await updater.check(trigger: .manual)
        await updater.download()
        XCTAssertEqual(updater.snapshot.phase, .readyToInstall(release: release, installability: .automatic, gate: .ready))

        activity.value = true
        await updater.install(mode: .now)

        XCTAssertEqual(platform.installCalls, 0)
        XCTAssertEqual(updater.snapshot.phase, .readyToInstall(release: release, installability: .automatic, gate: .blockedByOperation))
    }

    func testInstallClearsPendingUpdateRelaunchesAndTerminatesCurrentApplication() async {
        let release = makeRelease(version: "2.0.0")
        let platform = TestBundlePlatform()
        let store = TestUpdateStore()
        var terminateCalls = 0
        let updater = makeUpdater(
            platform: platform,
            store: store,
            applicationTerminator: { terminateCalls += 1 }
        )

        await updater.check(trigger: .manual)
        await updater.download()
        XCTAssertNotNil(store.pendingUpdate)

        await updater.install(mode: .now)

        XCTAssertEqual(platform.installCalls, 1)
        XCTAssertEqual(platform.relaunchCalls, 1)
        XCTAssertEqual(terminateCalls, 1)
        XCTAssertNil(store.pendingUpdate)
        XCTAssertEqual(updater.snapshot.phase, .restarting(version: release.version))
    }

    func testTerminateApplicationForRelaunchEndsSheetsBeforeTerminatingAndFallsBackToExit() async {
        var events: [String] = []
        let exitExpectation = expectation(description: "Fallback exit(0) invoked")
        DesktopAppUpdater.terminateApplicationForRelaunch(
            endSheets: { events.append("endSheets") },
            requestTerminate: { events.append("terminate") },
            fallbackDelay: .milliseconds(20),
            retryGraceDelay: .milliseconds(20),
            forceExit: { code in
                events.append("exit:\(code)")
                exitExpectation.fulfill()
            }
        )

        XCTAssertEqual(events, ["endSheets"])
        await fulfillment(of: [exitExpectation], timeout: 2.0)
        XCTAssertEqual(events.first, "endSheets")
        XCTAssertTrue(events.contains("terminate"), "Expected terminate call, got: \(events)")
        XCTAssertEqual(events.last, "exit:0", "Expected fallback exit(0), got: \(events)")
    }

    func testTerminateApplicationForRelaunchSkipsForceExitWhileTerminationCoordinatorIsBusy() async {
        var events: [String] = []
        DesktopAppUpdater.terminateApplicationForRelaunch(
            endSheets: { events.append("endSheets") },
            requestTerminate: { events.append("terminate") },
            isTerminationBusy: { true },
            fallbackDelay: .milliseconds(20),
            retryGraceDelay: .milliseconds(20),
            forceExit: { code in events.append("exit:\(code)") }
        )

        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(events, ["endSheets", "terminate"])
        XCTAssertFalse(events.contains("exit:0"))
    }

    func testRelaunchFailureRetainsInstalledReleaseAndRetriesRelaunchWithoutReinstalling() async {
        let release = makeRelease(version: "2.0.0")
        let platform = TestBundlePlatform()
        platform.relaunchErrors = [.relaunchFailed]
        var terminateCalls = 0
        let updater = makeUpdater(
            platform: platform,
            applicationTerminator: { terminateCalls += 1 }
        )

        await updater.check(trigger: .manual)
        await updater.download()
        await updater.install(mode: .now)

        XCTAssertEqual(platform.installCalls, 1)
        XCTAssertEqual(platform.relaunchCalls, 1)
        XCTAssertEqual(terminateCalls, 0)
        guard case let .failed(failure) = updater.snapshot.phase else {
            return XCTFail("Expected install failure when relaunch throws")
        }
        XCTAssertEqual(failure.stage, .install)
        XCTAssertEqual(failure.recovery, .retryInstall)

        // Retrying install after swap succeeded should retry relaunch directly without re-swapping.
        await updater.install(mode: .now)

        XCTAssertEqual(platform.installCalls, 1)
        XCTAssertEqual(platform.relaunchCalls, 2)
        XCTAssertEqual(terminateCalls, 1)
        XCTAssertEqual(updater.snapshot.phase, .restarting(version: release.version))
    }

    func testDownloadIsolatesArchiveByVersionAndIgnoresConcurrentReentry() async {
        let release = makeRelease(version: "2.1.0")
        let feed = TestReleaseFeed(latest: .success(release), history: .success([release]))
        let downloader = RecordingSuspendingArchiveDownloader()
        let updater = makeUpdater(feed: feed, downloader: downloader)

        await updater.check(trigger: .manual)
        let firstTask = Task { await updater.download() }
        await downloader.waitUntilStarted()
        // Re-entering download while already preparing must be a no-op.
        await updater.download()
        downloader.resume()
        await firstTask.value

        XCTAssertEqual(downloader.calls, 1)
        XCTAssertTrue(
            downloader.lastDestinationURL?.path.contains("/downloads/2.1.0/Skill-Flow-arm64.zip") == true,
            "Expected version-scoped archive path, got: \(String(describing: downloader.lastDestinationURL))"
        )
    }

    private nonisolated static let archiveSHA256 = SHA256.hash(data: Data("archive".utf8))
        .map { String(format: "%02x", $0) }
        .joined()

    private func makeUpdater(
        version: String = "1.0.0",
        feed: TestReleaseFeed? = nil,
        downloader: (any ArchiveDownloadAdapter)? = nil,
        platform: (any BundlePlatformAdapter)? = nil,
        store: TestUpdateStore? = nil,
        now: Date = Date(timeIntervalSince1970: 10_000),
        isProtectedOperationActive: @escaping @Sendable () -> Bool = { false },
        checksumLoader: (@Sendable (URL) async throws -> Data)? = nil,
        applicationTerminator: @escaping @MainActor @Sendable () -> Void = {}
    ) -> DesktopAppUpdater {
        let feed = feed ?? TestReleaseFeed(latest: .success(makeRelease(version: "2.0.0")), history: .success([makeRelease(version: "2.0.0")]))
        return DesktopAppUpdater(
            currentVersion: version,
            releaseFeed: feed,
            archiveDownloader: downloader ?? TestArchiveDownloader(),
            bundlePlatform: platform ?? TestBundlePlatform(),
            store: store ?? TestUpdateStore(),
            currentBundleURL: URL(fileURLWithPath: "/Applications/Skill Flow.app"),
            now: { now },
            isProtectedOperationActive: isProtectedOperationActive,
            checksumLoader: checksumLoader ?? { _ in
                Data("\(Self.archiveSHA256)  Skill-Flow-arm64.zip\n".utf8)
            },
            applicationTerminator: applicationTerminator
        )
    }

    private func makeRelease(version: String, notes: String = "", includeChecksum: Bool = true) -> DesktopReleaseSummary {
        DesktopReleaseSummary(
            version: version,
            releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v\(version)")!,
            archiveURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v\(version)/Skill-Flow-arm64.zip"),
            installerURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v\(version)/Skill-Flow-arm64.dmg"),
            checksumURL: includeChecksum ? URL(string: "https://github.com/VintLin/skill-flow/releases/download/v\(version)/sha256.txt") : nil,
            notes: notes,
            assetSize: 10
        )
    }
}

private enum TestError: Error {
    case failed
}

private final class TestReleaseFeed: ReleaseFeedAdapter, @unchecked Sendable {
    let latestResult: Result<DesktopReleaseSummary, Error>
    let historyResult: Result<[DesktopReleaseSummary], Error>
    private(set) var latestCalls = 0
    private(set) var historyCalls = 0

    init(latest: Result<DesktopReleaseSummary, Error>, history: Result<[DesktopReleaseSummary], Error>? = nil) {
        self.latestResult = latest
        self.historyResult = history ?? latest.map { [$0] }
    }

    func fetchLatestRelease() async throws -> DesktopReleaseSummary {
        latestCalls += 1
        return try latestResult.get()
    }

    func fetchReleaseHistory() async throws -> [DesktopReleaseSummary] {
        historyCalls += 1
        return try historyResult.get()
    }
}

private final class TestArchiveDownloader: ArchiveDownloadAdapter, @unchecked Sendable {
    private(set) var calls = 0

    func download(from sourceURL: URL, to destinationURL: URL, expectedSize: Int64?, progress: @Sendable @escaping (ArchiveDownloadProgress) -> Void) async throws {
        calls += 1
        FileManager.default.createFile(atPath: destinationURL.path, contents: Data("archive".utf8))
        progress(.init(receivedBytes: expectedSize ?? 7, totalBytes: expectedSize ?? 7, speedBytesPerSecond: 100))
    }
}

private final class TestBundlePlatform: BundlePlatformAdapter, @unchecked Sendable {
    let installability: Installability
    let stagingDirectoryURL: URL?
    var installError: BundlePlatformError?
    var relaunchErrors: [BundlePlatformError] = []
    private(set) var steps: [PrepareStep] = []
    private(set) var installCalls = 0
    private(set) var relaunchCalls = 0
    private(set) var quitInstallCalls = 0
    private(set) var stagedURL: URL?

    init(
        installError: BundlePlatformError? = nil,
        installability: Installability = .automatic,
        stagingDirectoryURL: URL? = nil
    ) {
        self.installError = installError
        self.installability = installability
        self.stagingDirectoryURL = stagingDirectoryURL
    }

    func assessInstallability(for bundleURL: URL) -> Installability { installability }

    func stagingDirectory(for bundleURL: URL) throws -> URL {
        let directory = stagingDirectoryURL ?? FileManager.default.temporaryDirectory.appendingPathComponent("skillflow-test-update", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    func prepare(archiveURL: URL, release: DesktopReleaseSummary, progress: @Sendable @escaping (PrepareStep) -> Void) async throws -> URL {
        let staged = archiveURL.deletingLastPathComponent().appendingPathComponent("payload")
        FileManager.default.createFile(atPath: staged.path, contents: Data())
        stagedURL = staged
        steps = [.unpacking, .verifyingSignature]
        steps.forEach(progress)
        return staged
    }

    func validateStagedBundle(_ bundleURL: URL, for currentBundleURL: URL, release: DesktopReleaseSummary) throws {}

    func install(stagedBundleURL: URL, currentBundleURL: URL, installability: Installability) throws {
        installCalls += 1
        if let installError { throw installError }
    }

    func relaunch(updatedBundleURL: URL) throws {
        relaunchCalls += 1
        if !relaunchErrors.isEmpty {
            throw relaunchErrors.removeFirst()
        }
    }

    func installOnQuit(stagedBundleURL: URL, currentBundleURL: URL) throws -> Bool {
        quitInstallCalls += 1
        return true
    }

    func cleanupStaleStaging() throws {}
}

private final class FailingOnceArchiveDownloader: ArchiveDownloadAdapter, @unchecked Sendable {
    private(set) var calls = 0

    func download(
        from _: URL,
        to destinationURL: URL,
        expectedSize: Int64?,
        progress: @Sendable @escaping (ArchiveDownloadProgress) -> Void
    ) async throws {
        calls += 1
        if calls == 1 {
            throw TestError.failed
        }
        FileManager.default.createFile(atPath: destinationURL.path, contents: Data("archive".utf8))
        progress(.init(receivedBytes: expectedSize ?? 7, totalBytes: expectedSize ?? 7, speedBytesPerSecond: 100))
    }
}

private final class TestUpdateStore: UpdateStoreAdapter, @unchecked Sendable {
    var lastCheckedAt: Date?
    var pendingUpdate: PendingUpdate?
    var quietUntil: Date?
    var preferences: UpdatePreferences

    init(lastCheckedAt: Date? = nil, preferences: UpdatePreferences = .init()) {
        self.lastCheckedAt = lastCheckedAt
        self.preferences = preferences
    }
}

private final class ActivityBox: @unchecked Sendable {
    var value: Bool

    init(value: Bool) {
        self.value = value
    }
}

private final class PhaseBox: @unchecked Sendable {
    var step: PrepareStep?
}

private final class UpdaterBox: @unchecked Sendable {
    weak var updater: DesktopAppUpdater?
}

private final class RecordingSuspendingArchiveDownloader: ArchiveDownloadAdapter, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls = 0
    private var _lastDestinationURL: URL?
    private var started = false
    private var startedContinuation: CheckedContinuation<Void, Never>?
    private var resumeContinuation: CheckedContinuation<Void, Never>?
    private var resumed = false

    var calls: Int {
        lock.withLock { _calls }
    }

    var lastDestinationURL: URL? {
        lock.withLock { _lastDestinationURL }
    }

    func waitUntilStarted() async {
        await withCheckedContinuation { continuation in
            let alreadyStarted = lock.withLock { () -> Bool in
                if started { return true }
                startedContinuation = continuation
                return false
            }
            if alreadyStarted {
                continuation.resume()
            }
        }
    }

    func resume() {
        let continuation = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            resumed = true
            let pending = resumeContinuation
            resumeContinuation = nil
            return pending
        }
        continuation?.resume()
    }

    func download(from sourceURL: URL, to destinationURL: URL, expectedSize: Int64?, progress: @Sendable @escaping (ArchiveDownloadProgress) -> Void) async throws {
        let notifyStarted = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            _calls += 1
            _lastDestinationURL = destinationURL
            started = true
            let pending = startedContinuation
            startedContinuation = nil
            return pending
        }
        notifyStarted?.resume()

        await withCheckedContinuation { continuation in
            let alreadyResumed = lock.withLock { () -> Bool in
                if resumed { return true }
                resumeContinuation = continuation
                return false
            }
            if alreadyResumed {
                continuation.resume()
            }
        }

        FileManager.default.createFile(atPath: destinationURL.path, contents: Data("archive".utf8))
        progress(.init(receivedBytes: expectedSize ?? 7, totalBytes: expectedSize ?? 7, speedBytesPerSecond: 100))
    }
}
