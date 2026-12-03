import AppKit
import Foundation
import SwiftUI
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

    func testDesktopUpdateDetailViewRendersMarkdownReleaseNotesAndBackgroundAction() {
        let release = DesktopReleaseInfo(
            version: "2.0.0",
            releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v2.0.0")!,
            archiveURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v2.0.0/Skill-Flow-universal.zip")!,
            checksumURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v2.0.0/sha256.txt")!,
            notes: "# Highlights\r\n\r\n- Added **Markdown** release notes\r\n- Added [details](https://example.com)"
        )

        let tab = DesktopUpdateDetailView.releaseNotesDocument(for: release)
        XCTAssertEqual(tab.path, "2.0.0.md")
        XCTAssertTrue(tab.isMarkdown)
        XCTAssertTrue(tab.isLoaded)
        XCTAssertFalse(tab.content.contains("\r"))
        XCTAssertTrue(tab.content.contains("# Highlights\n\n- Added **Markdown** release notes"))

        XCTAssertTrue(DesktopUpdateDetailView.showsBackgroundDownloadAction(for: .downloading))
        XCTAssertTrue(DesktopUpdateDetailView.showsBackgroundDownloadAction(for: .downloaded))
        XCTAssertTrue(DesktopUpdateDetailView.showsBackgroundDownloadAction(for: .verifying))
        XCTAssertFalse(DesktopUpdateDetailView.showsBackgroundDownloadAction(for: .available))
        XCTAssertFalse(DesktopUpdateDetailView.showsBackgroundDownloadAction(for: .readyToInstall))

        let en = Locale(identifier: "en")
        let zh = Locale(identifier: "zh-Hans")
        let ja = Locale(identifier: "ja")
        XCTAssertEqual(DesktopUpdateDetailView.actionTitle(for: .available, failureKind: nil, locale: en), "Download update")
        XCTAssertEqual(DesktopUpdateDetailView.actionTitle(for: .readyToInstall, failureKind: nil, locale: zh), "重启并更新")
        XCTAssertEqual(DesktopUpdateDetailView.actionTitle(for: .installing, failureKind: nil, locale: zh), "重启并更新")
        XCTAssertEqual(DesktopUpdateDetailView.actionTitle(for: .failed, failureKind: .download, locale: ja), "ダウンロードを再試行")
        XCTAssertEqual(DesktopUpdateDetailView.actionTitle(for: .failed, failureKind: .install, locale: en), "Retry install")
        XCTAssertEqual(DesktopUpdateDetailView.actionTitle(for: .failed, failureKind: .install, locale: zh), "重试安装")
        XCTAssertEqual(DesktopUpdateDetailView.actionTitle(for: .failed, failureKind: .install, locale: ja), "インストールを再試行")
        XCTAssertEqual(DesktopUpdateDetailView.actionTitle(for: .failed, failureKind: .check, locale: en), "Retry check")

        let defaults = UserDefaults(suiteName: #function)!
        defaults.removePersistentDomain(forName: #function)
        defer { defaults.removePersistentDomain(forName: #function) }
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: E2EUpdateChecker(release: release),
            currentVersionProvider: { "1.0.0" }
        )

        let hostingView = NSHostingView(
            rootView: DesktopUpdateDetailView(
                viewModel: viewModel,
                theme: .light,
                onClose: {},
                isCompact: true
            )
        )
        hostingView.frame = NSRect(x: 0, y: 0, width: 344, height: 470)
        hostingView.layoutSubtreeIfNeeded()
        XCTAssertEqual(hostingView.fittingSize.width, 344, accuracy: 344)
    }

    func testHomeUpdateIndicatorVisibilityIconAndProgressHeightContract() {
        for visibleStatus: SettingsViewModel.UpdateStatus in [
            .available, .updateAvailable, .downloading, .downloaded,
            .verifying, .readyToInstall, .installing, .restarting, .failed,
        ] {
            XCTAssertTrue(MainView.isApplicationUpdateIndicatorVisible(for: visibleStatus))
        }

        for hiddenStatus: SettingsViewModel.UpdateStatus in [
            .idle, .checking, .upToDate, .runningNewerBuild, .installerOpened,
        ] {
            XCTAssertFalse(MainView.isApplicationUpdateIndicatorVisible(for: hiddenStatus))
        }

        XCTAssertEqual(MainView.applicationUpdateIndicatorSymbol(for: .available), "arrow.up")
        XCTAssertEqual(MainView.applicationUpdateIndicatorSymbol(for: .downloading), "arrow.up")
        XCTAssertEqual(MainView.applicationUpdateIndicatorSymbol(for: .readyToInstall), "arrow.up")
        XCTAssertEqual(MainView.applicationUpdateIndicatorSymbol(for: .failed), "exclamationmark.triangle.fill")

        XCTAssertNil(MainView.applicationUpdateIndicatorProgressHeight(status: .available, progress: 0.5))
        XCTAssertNil(MainView.applicationUpdateIndicatorProgressHeight(status: .readyToInstall, progress: 1.0))
        XCTAssertEqual(
            MainView.applicationUpdateIndicatorProgressHeight(status: .downloading, progress: 0.5, buttonSize: 34) ?? -1,
            17,
            accuracy: 0.001
        )
        XCTAssertEqual(
            MainView.applicationUpdateIndicatorProgressHeight(status: .verifying, progress: 0.2, buttonSize: 34) ?? -1,
            34,
            accuracy: 0.001
        )
        XCTAssertEqual(
            MainView.applicationUpdateIndicatorProgressHeight(status: .downloaded, progress: 0.2, buttonSize: 34) ?? -1,
            34,
            accuracy: 0.001
        )
        XCTAssertEqual(
            MainView.applicationUpdateIndicatorProgressHeight(status: .downloading, progress: -0.2, buttonSize: 34) ?? -1,
            0,
            accuracy: 0.001
        )

        let searchWithoutUpdate = MainView.homeMainHeaderSearchWidth(
            forMainColumnWidth: 680,
            reservedHorizontalPadding: 32,
            includesSidebarToggle: false,
            includesUpdateIndicator: false
        )
        let searchWithUpdate = MainView.homeMainHeaderSearchWidth(
            forMainColumnWidth: 680,
            reservedHorizontalPadding: 32,
            includesSidebarToggle: false,
            includesUpdateIndicator: true
        )
        XCTAssertLessThan(searchWithUpdate, searchWithoutUpdate)
    }
}

private struct E2EUpdateChecker: DesktopUpdateChecking {
    let release: DesktopReleaseInfo

    func fetchLatestRelease() async throws -> DesktopReleaseInfo { release }
    func fetchReleaseHistory() async throws -> [DesktopReleaseInfo] { [release] }
}
