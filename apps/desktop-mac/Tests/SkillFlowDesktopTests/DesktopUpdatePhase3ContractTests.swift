import Foundation
import XCTest

@testable import SkillFlowDesktop

@MainActor
final class DesktopUpdatePhase3ContractTests: XCTestCase {
    func testBackgroundCheckFailureStaysHiddenWhileManualFailureUsesIndicator() {
        let release = release(version: "2.0.0")
        let backgroundFailure = UpdateFailure(
            stage: .check,
            recovery: .retryCheck,
            release: release,
            isBackgroundCheck: true
        )
        let manualFailure = UpdateFailure(
            stage: .check,
            recovery: .retryCheck,
            release: release,
            isBackgroundCheck: false
        )

        XCTAssertFalse(AppUpdateIndicatorButton.isVisible(for: snapshot(phase: .failed(backgroundFailure))))
        XCTAssertTrue(AppUpdateIndicatorButton.isVisible(for: snapshot(phase: .failed(manualFailure))))
        XCTAssertFalse(AppUpdateIndicatorButton.usesAccentColor(for: snapshot(phase: .failed(manualFailure))))
    }

    func testDismissedIndicatorCanBeRestoredAndPreparingProgressUsesDownloadFraction() {
        let release = release(version: "2.0.0")
        let preparing = snapshot(phase: .preparing(
            release: release,
            step: .downloading(receivedBytes: 25, totalBytes: 100, speedBytesPerSecond: 10)
        ))

        XCTAssertTrue(preparing.showsHeaderIndicator)
        XCTAssertEqual(AppUpdateIndicatorButton.progressFraction(for: preparing) ?? -1, 0.25, accuracy: 0.001)

        let dismissed = AppUpdateSnapshot(
            currentVersion: "1.0.0",
            phase: preparing.phase,
            isBadgeDismissed: true
        )
        XCTAssertTrue(dismissed.isBadgeDismissed)
        XCTAssertFalse(dismissed.showsHeaderIndicator)
    }

    func testReadyAndBusyPhasesRemainVisible() {
        let release = release(version: "2.0.0")
        XCTAssertTrue(AppUpdateIndicatorButton.isVisible(for: snapshot(phase: .readyToInstall(release: release, installability: .automatic, gate: .ready))))
        XCTAssertTrue(AppUpdateIndicatorButton.isVisible(for: snapshot(phase: .installing(version: release.version))))
        XCTAssertTrue(AppUpdateIndicatorButton.isVisible(for: snapshot(phase: .restarting(version: release.version))))
    }

    func testFailureCarriesConcreteDetailMessageAndRetryStage() {
        let failure = UpdateFailure(
            stage: .install,
            recovery: .retryInstall,
            detailMessage: "The current app is not writable.",
            release: release(version: "2.0.0")
        )
        let phase = snapshot(phase: .failed(failure))

        XCTAssertEqual(phase.failure?.detailMessage, "The current app is not writable.")
        XCTAssertEqual(phase.failure?.stage, .install)
        XCTAssertEqual(phase.failure?.recovery, .retryInstall)
    }

    private func snapshot(phase: UpdatePhase) -> AppUpdateSnapshot {
        AppUpdateSnapshot(currentVersion: "1.0.0", phase: phase)
    }

    private func release(version: String) -> DesktopReleaseSummary {
        DesktopReleaseSummary(
            version: version,
            releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v\(version)")!,
            archiveURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v\(version)/Skill-Flow-arm64.zip")
        )
    }
}
