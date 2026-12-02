import Foundation
import XCTest

@testable import SkillFlowDesktop

@MainActor
final class DesktopApplicationUpdateE2ETests: XCTestCase {
    func testCheckDownloadVerifyAndInstallFlowThroughSettingsViewModel() async throws {
        let defaults = UserDefaults(suiteName: #function)!
        defaults.removePersistentDomain(forName: #function)
        defer { defaults.removePersistentDomain(forName: #function) }

        let release = DesktopReleaseInfo(
            version: "2.0.0",
            releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v2.0.0")!,
            archiveURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v2.0.0/Skill-Flow-universal.zip")!,
            checksumURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v2.0.0/sha256.txt")!,
            notes: "Update flow E2E"
        )
        let prepared = DesktopPreparedUpdate(
            version: release.version,
            archiveURL: URL(fileURLWithPath: "/tmp/skill-flow-update.zip"),
            stagedAppURL: URL(fileURLWithPath: "/tmp/Skill Flow.app")
        )
        var prepareCalls = 0
        var installCalls = 0

        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: E2EUpdateChecker(release: release),
            currentVersionProvider: { "1.0.0" },
            updatePreparer: { discovered, _ in
                prepareCalls += 1
                XCTAssertEqual(discovered, release)
                return prepared
            },
            preparedUpdateInstaller: { installed in
                installCalls += 1
                XCTAssertEqual(installed, prepared)
            }
        )

        await viewModel.checkForUpdates()
        XCTAssertEqual(viewModel.updateStatus, .available)
        XCTAssertEqual(prepareCalls, 0)
        XCTAssertEqual(viewModel.releaseNotes.first?.notes, release.notes)

        await viewModel.downloadUpdate()
        XCTAssertEqual(viewModel.updateStatus, .readyToInstall)
        XCTAssertEqual(prepareCalls, 1)

        await viewModel.installUpdate()
        XCTAssertEqual(viewModel.updateStatus, .restarting)
        XCTAssertEqual(installCalls, 1)
    }
}

private struct E2EUpdateChecker: DesktopUpdateChecking {
    let release: DesktopReleaseInfo

    func fetchLatestRelease() async throws -> DesktopReleaseInfo { release }
    func fetchReleaseHistory() async throws -> [DesktopReleaseInfo] { [release] }
}
