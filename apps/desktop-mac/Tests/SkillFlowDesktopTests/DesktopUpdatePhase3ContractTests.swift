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

    func testUpToDateStatusTextUsesLocalizedJustNowAndLocaleBoundRelativeTime() {
        let now = Date(timeIntervalSince1970: 1_750_000_000)

        let zhJustNow = DesktopUpdateDetailView.upToDateStatusText(
            currentVersion: "1.6.26",
            checkedAt: now,
            now: now,
            locale: Locale(identifier: "zh-Hans")
        )
        XCTAssertTrue(zhJustNow.contains("刚刚"), "Unexpected zh-Hans just-now text: \(zhJustNow)")
        XCTAssertFalse(zhJustNow.contains("in 0 seconds"))

        let enJustNow = DesktopUpdateDetailView.upToDateStatusText(
            currentVersion: "1.6.26",
            checkedAt: now.addingTimeInterval(2),
            now: now,
            locale: Locale(identifier: "en")
        )
        XCTAssertTrue(enJustNow.contains("just now"), "Unexpected en just-now text: \(enJustNow)")

        let jaJustNow = DesktopUpdateDetailView.upToDateStatusText(
            currentVersion: "1.6.26",
            checkedAt: now.addingTimeInterval(-10),
            now: now,
            locale: Locale(identifier: "ja")
        )
        XCTAssertTrue(jaJustNow.contains("たった今"), "Unexpected ja just-now text: \(jaJustNow)")

        let fiveMinutesAgo = now.addingTimeInterval(-300)
        let zhRelative = DesktopUpdateDetailView.upToDateStatusText(
            currentVersion: "1.6.26",
            checkedAt: fiveMinutesAgo,
            now: now,
            locale: Locale(identifier: "zh-Hans")
        )
        XCTAssertTrue(zhRelative.contains("5分钟前") || zhRelative.contains("5 分钟前"), "Unexpected zh-Hans relative text: \(zhRelative)")

        let enRelative = DesktopUpdateDetailView.upToDateStatusText(
            currentVersion: "1.6.26",
            checkedAt: fiveMinutesAgo,
            now: now,
            locale: Locale(identifier: "en")
        )
        XCTAssertTrue(enRelative.contains("5 minutes ago"), "Unexpected en relative text: \(enRelative)")

        let jaRelative = DesktopUpdateDetailView.upToDateStatusText(
            currentVersion: "1.6.26",
            checkedAt: fiveMinutesAgo,
            now: now,
            locale: Locale(identifier: "ja")
        )
        XCTAssertTrue(jaRelative.contains("5分前") || jaRelative.contains("5 分前"), "Unexpected ja relative text: \(jaRelative)")
    }

    func testSettingsUpdateProgressTitleFormatsAllPrepareStepsWithoutFormatMismatchCrash() {
        let locales = [Locale(identifier: "en"), Locale(identifier: "zh-Hans"), Locale(identifier: "ja")]
        let steps: [PrepareStep] = [
            .downloading(receivedBytes: 0, totalBytes: 52_000_000, speedBytesPerSecond: 0),
            .downloading(receivedBytes: 652_251, totalBytes: 52_000_000, speedBytesPerSecond: 500_000),
            .downloading(receivedBytes: 26_000_000, totalBytes: 52_000_000, speedBytesPerSecond: 1_000_000),
            .downloading(receivedBytes: 52_000_000, totalBytes: 52_000_000, speedBytesPerSecond: 1_000_000),
            .retrying(attempt: 2, maxAttempts: 3),
            .verifyingChecksum,
            .unpacking,
            .verifyingSignature,
        ]

        for locale in locales {
            for step in steps {
                let title = SettingsView.updateProgressTitle(for: step, locale: locale)
                XCTAssertFalse(title.isEmpty, "Empty progress title for \(step) in \(locale.identifier)")
                XCTAssertFalse(title.contains("(null)"), "Unexpected null placeholder for \(step): \(title)")
            }
            let onePercent = SettingsView.updateProgressTitle(
                for: .downloading(receivedBytes: 652_251, totalBytes: 52_000_000, speedBytesPerSecond: 500_000),
                locale: locale
            )
            XCTAssertTrue(onePercent.contains("1%"), "Expected 1% in progress title: \(onePercent)")
        }
    }

    func testOpenReleasesButtonTitleIsSelfDescribingAcrossLocales() {
        XCTAssertEqual(DesktopUpdateDetailView.openReleasesButtonTitle(locale: Locale(identifier: "zh-Hans")), "打开 Releases")
        XCTAssertEqual(DesktopUpdateDetailView.openReleasesButtonTitle(locale: Locale(identifier: "en")), "Open releases")
        XCTAssertEqual(DesktopUpdateDetailView.openReleasesButtonTitle(locale: Locale(identifier: "ja")), "Releases を開く")
    }

    func testSettingsProgressButtonTitleStaysCompactPercentageOnlyDuringDownload() {
        let zhLocale = Locale(identifier: "zh-Hans")
        let downloading = PrepareStep.downloading(receivedBytes: 27_100_000, totalBytes: 52_200_000, speedBytesPerSecond: 1_500_000)
        XCTAssertEqual(SettingsView.updateProgressButtonTitle(for: downloading, locale: zhLocale), "51%")
        XCTAssertEqual(SettingsView.updateProgressButtonTitle(for: .retrying(attempt: 2, maxAttempts: 5), locale: zhLocale), "2/5")
        XCTAssertFalse(SettingsView.updateProgressButtonTitle(for: .verifyingChecksum, locale: zhLocale).isEmpty)
        XCTAssertFalse(SettingsView.updateProgressButtonTitle(for: .unpacking, locale: zhLocale).isEmpty)
        XCTAssertFalse(SettingsView.updateProgressButtonTitle(for: .verifyingSignature, locale: zhLocale).isEmpty)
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
