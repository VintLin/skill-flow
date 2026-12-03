import Foundation
import XCTest

@testable import SkillFlowDesktop

final class DesktopUpdateLifecycleTests: XCTestCase {
    func testCanReplaceAppRequiresExistingAppBundleAndWritableParent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let appURL = root.appendingPathComponent("Skill Flow.app")
        try FileManager.default.createDirectory(at: appURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertTrue(DesktopUpdateInstaller.canReplaceApp(at: appURL))
        XCTAssertFalse(DesktopUpdateInstaller.canReplaceApp(at: root.appendingPathComponent("Skill Flow")))
    }

    func testCleanupBackupRemovesPreviousAppBackup() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let appURL = root.appendingPathComponent("Skill Flow.app")
        let backupURL = root.appendingPathComponent(".Skill Flow.app.update-backup")
        try FileManager.default.createDirectory(at: appURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: backupURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        DesktopUpdateInstaller.cleanupBackupIfPresent(for: appURL)

        XCTAssertFalse(FileManager.default.fileExists(atPath: backupURL.path))
    }

    func testRestoreBackupReplacesCurrentApp() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let appURL = root.appendingPathComponent("Skill Flow.app")
        let backupURL = root.appendingPathComponent(".Skill Flow.app.update-backup")
        try FileManager.default.createDirectory(at: appURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: backupURL, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: appURL.appendingPathComponent("version"))
        try Data("old".utf8).write(to: backupURL.appendingPathComponent("version"))
        defer { try? FileManager.default.removeItem(at: root) }

        DesktopUpdateInstaller.restoreBackupIfPresent(for: appURL)

        XCTAssertEqual(try String(contentsOf: appURL.appendingPathComponent("version"), encoding: .utf8), "old")
        XCTAssertFalse(FileManager.default.fileExists(atPath: backupURL.path))
    }

    func testSupportsArchitectureIgnoresTrailingNewlinesAndMatchesUniversalSlices() {
        XCTAssertTrue(DesktopUpdateInstaller.supportsArchitecture("arm64\n", expected: "arm64"))
        XCTAssertTrue(DesktopUpdateInstaller.supportsArchitecture("x86_64\n", expected: "x86_64"))
        XCTAssertTrue(DesktopUpdateInstaller.supportsArchitecture("x86_64 arm64\n", expected: "arm64"))
        XCTAssertTrue(DesktopUpdateInstaller.supportsArchitecture("x86_64 arm64\n", expected: "x86_64"))
        XCTAssertFalse(DesktopUpdateInstaller.supportsArchitecture("x86_64\n", expected: "arm64"))
    }

}
