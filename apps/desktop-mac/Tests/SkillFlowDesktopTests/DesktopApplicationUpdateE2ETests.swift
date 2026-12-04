import CryptoKit
import Foundation
import SwiftUI
import XCTest

@testable import SkillFlowDesktop

@MainActor
final class DesktopApplicationUpdateE2ETests: XCTestCase {
    func testEndToEndUpdateFlowAcrossHomeMenuBarSettingsDetailAndQuitSwap() async {
        let release = DesktopReleaseSummary(
            version: "2.0.0",
            releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v2.0.0")!,
            archiveURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v2.0.0/Skill-Flow-arm64.zip")!,
            installerURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v2.0.0/Skill-Flow-arm64.dmg")!,
            checksumURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v2.0.0/sha256.txt")!,
            notes: "## Features\n- Unified updater",
            assetSize: 7
        )
        let archiveData = Data("archive".utf8)
        let sha256 = SHA256.hash(data: archiveData).map { String(format: "%02x", $0) }.joined()
        let feed = E2EReleaseFeed(release: release)
        let downloader = E2EDownloader(payload: archiveData)
        let platform = E2EBundlePlatform()
        let store = E2EUpdateStore()
        let operationRunning = E2EFlag(true)

        let updater = DesktopAppUpdater(
            currentVersion: "1.0.0",
            releaseFeed: feed,
            archiveDownloader: downloader,
            bundlePlatform: platform,
            store: store,
            currentBundleURL: URL(fileURLWithPath: "/Applications/Skill Flow.app"),
            isProtectedOperationActive: { operationRunning.value },
            checksumLoader: { _ in Data("\(sha256)  Skill-Flow-arm64.zip\n".utf8) }
        )

        let settingsViewModel = SettingsViewModel(
            state: DesktopAppState(),
            updater: updater
        )

        // 1. Check discovers release without downloading by default; Home & MenuBar indicators light up.
        await updater.check(trigger: .manual)
        XCTAssertEqual(settingsViewModel.updateSnapshot.phase, .available(release: release, installability: .automatic))
        XCTAssertTrue(AppUpdateIndicatorButton.isVisible(for: settingsViewModel.updateSnapshot))
        XCTAssertTrue(AppUpdateIndicatorButton.usesAccentColor(for: settingsViewModel.updateSnapshot))

        // 2. User dismisses Home indicator for 72h; Settings stays updated and can restore it.
        updater.setHeaderBadgeDismissed(true)
        XCTAssertFalse(AppUpdateIndicatorButton.isVisible(for: settingsViewModel.updateSnapshot))
        XCTAssertTrue(settingsViewModel.updateSnapshot.isBadgeDismissed)
        updater.setHeaderBadgeDismissed(false)
        XCTAssertTrue(AppUpdateIndicatorButton.isVisible(for: settingsViewModel.updateSnapshot))

        // 3. Explicit download prepares and verifies archive; blocked while protected Group Operation runs.
        await updater.download()
        XCTAssertEqual(
            settingsViewModel.updateSnapshot.phase,
            .readyToInstall(release: release, installability: .automatic, gate: .blockedByOperation)
        )

        // 4. Detail sheet queues Restart when finished, and Settings/Detail render cleanly.
        _ = DesktopUpdateDetailView(viewModel: settingsViewModel, theme: .light, onClose: {})
        _ = SettingsView(
            viewModel: settingsViewModel,
            theme: .light
        )
        await updater.install(mode: .whenIdle)
        XCTAssertEqual(
            settingsViewModel.updateSnapshot.phase,
            .readyToInstall(release: release, installability: .automatic, gate: .waitingForIdle)
        )

        // 5. Canceling waiting returns to blockedByOperation; once idle, quit-time install swaps silently.
        updater.cancelPendingRestart()
        XCTAssertEqual(
            settingsViewModel.updateSnapshot.phase,
            .readyToInstall(release: release, installability: .automatic, gate: .blockedByOperation)
        )
        operationRunning.value = false
        updater.notifyProtectedOperationStateChanged()
        XCTAssertEqual(
            settingsViewModel.updateSnapshot.phase,
            .readyToInstall(release: release, installability: .automatic, gate: .ready)
        )
        XCTAssertTrue(updater.installOnQuitIfReady())
        XCTAssertEqual(platform.quitInstallCalls, 1)
    }

    func testProtectedOperationCompletionTriggersQueuedInstallEndToEnd() async {
        let release = DesktopReleaseSummary(
            version: "2.1.0",
            releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v2.1.0")!,
            archiveURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v2.1.0/Skill-Flow-arm64.zip")!,
            checksumURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v2.1.0/sha256.txt")!,
            notes: "- Fix",
            assetSize: 7
        )
        let archiveData = Data("archive".utf8)
        let sha256 = SHA256.hash(data: archiveData).map { String(format: "%02x", $0) }.joined()
        let platform = E2EBundlePlatform()
        let operationRunning = E2EFlag(true)
        var terminateCalls = 0

        let updater = DesktopAppUpdater(
            currentVersion: "1.0.0",
            releaseFeed: E2EReleaseFeed(release: release),
            archiveDownloader: E2EDownloader(payload: archiveData),
            bundlePlatform: platform,
            store: E2EUpdateStore(),
            currentBundleURL: URL(fileURLWithPath: "/Applications/Skill Flow.app"),
            isProtectedOperationActive: { operationRunning.value },
            checksumLoader: { _ in Data("\(sha256)  Skill-Flow-arm64.zip\n".utf8) },
            applicationTerminator: { terminateCalls += 1 }
        )

        await updater.check(trigger: .manual)
        await updater.download()
        await updater.install(mode: .whenIdle)
        XCTAssertEqual(platform.installCalls, 0)

        operationRunning.value = false
        updater.notifyProtectedOperationStateChanged()
        try? await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(platform.installCalls, 1)
        XCTAssertEqual(platform.relaunchCalls, 1)
        XCTAssertEqual(terminateCalls, 1)
        XCTAssertEqual(updater.snapshot.phase, .restarting(version: "2.1.0"))
    }
}

private final class E2EFlag: @unchecked Sendable {
    var value: Bool
    init(_ value: Bool) { self.value = value }
}

private struct E2EReleaseFeed: ReleaseFeedAdapter {
    let release: DesktopReleaseSummary
    func fetchLatestRelease() async throws -> DesktopReleaseSummary { release }
    func fetchReleaseHistory() async throws -> [DesktopReleaseSummary] { [release] }
}

private struct E2EDownloader: ArchiveDownloadAdapter {
    let payload: Data
    func download(from sourceURL: URL, to destinationURL: URL, expectedSize: Int64?, progress: @Sendable @escaping (ArchiveDownloadProgress) -> Void) async throws {
        try payload.write(to: destinationURL)
        progress(.init(receivedBytes: Int64(payload.count), totalBytes: Int64(payload.count), speedBytesPerSecond: 100))
    }
}

private final class E2EBundlePlatform: BundlePlatformAdapter, @unchecked Sendable {
    private(set) var installCalls = 0
    private(set) var relaunchCalls = 0
    private(set) var quitInstallCalls = 0

    func assessInstallability(for bundleURL: URL) -> Installability { .automatic }
    func stagingDirectory(for bundleURL: URL) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("skillflow-e2e-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    func prepare(archiveURL: URL, release: DesktopReleaseSummary, progress: @Sendable @escaping (PrepareStep) -> Void) async throws -> URL {
        let staged = archiveURL.deletingLastPathComponent().appendingPathComponent("payload")
        FileManager.default.createFile(atPath: staged.path, contents: Data())
        progress(.unpacking)
        progress(.verifyingSignature)
        return staged
    }
    func validateStagedBundle(_ bundleURL: URL, for currentBundleURL: URL, release: DesktopReleaseSummary) throws {}
    func install(stagedBundleURL: URL, currentBundleURL: URL, installability: Installability) throws { installCalls += 1 }
    func relaunch(updatedBundleURL: URL) throws { relaunchCalls += 1 }
    func installOnQuit(stagedBundleURL: URL, currentBundleURL: URL) throws -> Bool {
        quitInstallCalls += 1
        return true
    }
    func cleanupStaleStaging() throws {}
}

private final class E2EUpdateStore: UpdateStoreAdapter, @unchecked Sendable {
    var lastCheckedAt: Date?
    var pendingUpdate: PendingUpdate?
    var quietUntil: Date?
    var preferences = UpdatePreferences()
}
