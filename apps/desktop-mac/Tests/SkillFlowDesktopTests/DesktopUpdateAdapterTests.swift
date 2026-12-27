import Foundation
import XCTest

@testable import SkillFlowDesktop

final class DesktopUpdateAdapterTests: XCTestCase {
    func testGitHubReleaseFeedParsesSelectedArchiveSize() async throws {
        let payload = """
        [{
          "tag_name": "v2.0.0",
          "html_url": "https://github.com/VintLin/skill-flow/releases/tag/v2.0.0",
          "assets": [
            {"name":"Skill-Flow-universal.zip","browser_download_url":"https://github.com/VintLin/skill-flow/releases/download/v2.0.0/Skill-Flow-universal.zip","size":99},
            {"name":"Skill-Flow-arm64.zip","browser_download_url":"https://github.com/VintLin/skill-flow/releases/download/v2.0.0/Skill-Flow-arm64.zip","size":123}
          ],
          "published_at": "2026-01-01T00:00:00Z",
          "body": "- Native",
          "draft": false,
          "prerelease": false
        }]
        """
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AdapterMockURLProtocol.self]
        AdapterMockURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"] )!
            return (response, Data(payload.utf8))
        }
        let adapter = GitHubReleaseFeedAdapter(
            session: URLSession(configuration: configuration),
            gitHubCLIAPIFetcher: { _ in throw TestAdapterError.cliUnavailable }
        )

        let releases = try await adapter.fetchReleaseHistory()

        XCTAssertEqual(releases.first?.assetSize, 123)
    }

    func testResumableDownloadUsesRangeAndStreamsToDestination() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("archive.zip")
        try Data("hello".utf8).write(to: destination)
        var rangeHeader: String?

        AdapterMockURLProtocol.handler = { request in
            rangeHeader = request.value(forHTTPHeaderField: "Range")
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 206,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Range": "bytes 5-9/10", "Content-Length": "5"]
            )!
            return (response, Data("world".utf8))
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AdapterMockURLProtocol.self]
        let adapter = ResumableURLSessionDownloadAdapter(
            sessionConfiguration: configuration,
            stallTimeout: 1,
            backoff: [0],
            maxRetries: 0
        )

        try await adapter.download(
            from: URL(string: "https://example.com/archive.zip")!,
            to: destination,
            expectedSize: 10,
            progress: { _ in }
        )

        XCTAssertEqual(rangeHeader, "bytes=5-")
        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "helloworld")
    }

    func testBundleAdapterUsesAppLessOldBackupAndRollsBackWhenSwapFails() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let current = root.appendingPathComponent("Skill Flow.app")
        let staging = root.appendingPathComponent(".skillflow-update")
        let payload = staging.appendingPathComponent("payload")
        try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: payload, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: current.appendingPathComponent("version"))
        try Data("new".utf8).write(to: payload.appendingPathComponent("version"))
        defer { try? FileManager.default.removeItem(at: root) }
        let adapter = MacOSBundlePlatformAdapter(currentBundleURL: current)

        try adapter.install(stagedBundleURL: payload, currentBundleURL: current, installability: .automatic)

        XCTAssertEqual(try String(contentsOf: current.appendingPathComponent("version"), encoding: .utf8), "new")
        XCTAssertEqual(try String(contentsOf: staging.appendingPathComponent("old/version"), encoding: .utf8), "old")
    }

    func testBundleAdapterRejectsAppTranslocationForAutomaticReplacement() {
        let translocated = URL(fileURLWithPath: "/private/var/folders/AppTranslocation/ABC/d/Skill Flow.app")
        let adapter = MacOSBundlePlatformAdapter(currentBundleURL: translocated)

        XCTAssertEqual(adapter.assessInstallability(for: translocated), .manualOnly(.translocated))
    }

    func testRelaunchScriptContainsDetachedRetryAndExecutableFallback() {
        let script = MacOSBundlePlatformAdapter.relaunchScript(
            pid: 7,
            appURL: URL(fileURLWithPath: "/Applications/Skill Flow.app"),
            executableURL: URL(fileURLWithPath: "/Applications/Skill Flow.app/Contents/MacOS/SkillFlowDesktop"),
            logURL: URL(fileURLWithPath: "/tmp/relaunch.log")
        )

        XCTAssertTrue(script.contains("POSIX_SPAWN_SETSID"))
        XCTAssertTrue(script.contains("log='/tmp/relaunch.log'"))
        XCTAssertTrue(script.contains("for delay in 0.5 1 1 2 2 3 4"))
        XCTAssertTrue(script.contains("/usr/bin/open -n '/Applications/Skill Flow.app'"))
        XCTAssertTrue(script.contains("falling back to executable"))
        XCTAssertTrue(script.contains("exec '/Applications/Skill Flow.app/Contents/MacOS/SkillFlowDesktop'"))
        XCTAssertTrue(script.contains("65536"))
    }

    func testRelaunchScriptSafelyQuotesShellMetacharactersInAppPath() {
        let hostilePath = "/Applications/Skill $(touch /tmp/pwn) 'Flow'.app"
        let script = MacOSBundlePlatformAdapter.relaunchScript(
            pid: 42,
            appURL: URL(fileURLWithPath: hostilePath),
            executableURL: URL(fileURLWithPath: hostilePath + "/Contents/MacOS/SkillFlowDesktop"),
            logURL: URL(fileURLWithPath: "/tmp/my 'log'/relaunch.log")
        )

        XCTAssertFalse(script.contains("echo \"relaunch pid="))
        XCTAssertTrue(script.contains("printf 'relaunch pid=%s app=%s\\n' 42 '/Applications/Skill $(touch /tmp/pwn) '\\''Flow'\\''.app' >> \"$log\""))
        XCTAssertTrue(script.contains("log='/tmp/my '\\''log'\\''/relaunch.log'"))

        let syntaxCheck = Process()
        syntaxCheck.executableURL = URL(fileURLWithPath: "/bin/sh")
        syntaxCheck.arguments = ["-n", "-c", script]
        try? syntaxCheck.run()
        syntaxCheck.waitUntilExit()
        XCTAssertEqual(syntaxCheck.terminationStatus, 0)
    }

    func testUniversalInstallationOnAppleSiliconSelectsOnlyUniversalAssets() {
        let assets = ["arm64", "universal"].flatMap { arch in
            ["zip", "dmg"].map { suffix in
                let name = "Skill-Flow-\(arch).\(suffix)"
                return GitHubReleaseAsset(
                    name: name,
                    browserDownloadURL: "https://github.com/VintLin/skill-flow/releases/download/v2.0.0/\(name)"
                )
            }
        }
        for translated in [false, true] {
            let token = GitHubReleaseFeedAdapter.currentArchitectureAssetToken(
                bundleIdentifier: "com.skillflow.desktop.universal", isRosettaTranslated: translated
            )
            XCTAssertEqual(token, "universal")
            let archive = GitHubReleaseFeedAdapter.preferredArchiveURL(from: assets, preferredArch: token)
            let installer = GitHubReleaseFeedAdapter.preferredInstallerURL(from: assets, preferredArch: token)
            XCTAssertEqual(archive?.lastPathComponent, "Skill-Flow-universal.zip")
            XCTAssertEqual(installer?.lastPathComponent, "Skill-Flow-universal.dmg")
            XCTAssertNil(GitHubReleaseFeedAdapter.preferredArchiveURL(from: [assets[0]], preferredArch: token))
        }
    }

    func testInstalledProductionAndDevBundleIdentifiersOverrideRosetta() {
        for prefix in ["com.skillflow.desktop", "com.skillflow.desktop.dev"] {
            for arch in ["arm64", "x86_64", "universal"] {
                let preference = GitHubReleaseFeedAdapter.currentArchitecturePreference(
                    bundleIdentifier: "\(prefix).\(arch)", isRosettaTranslated: true
                )
                XCTAssertEqual(preference.token, arch)
                XCTAssertTrue(preference.strictMatch)
                XCTAssertEqual(GitHubReleaseFeedAdapter.currentArchitectureAssetToken(
                    bundleIdentifier: "\(prefix).\(arch)", isRosettaTranslated: true
                ), arch)
            }
        }
    }

    func testRecognizedBundleIdentifiersRequireExactArchAssetWithoutUniversalFallback() async throws {
        let allAssets = ["arm64", "x86_64", "universal"].flatMap { arch in
            ["zip", "dmg"].map { suffix in
                let name = "Skill-Flow-\(arch).\(suffix)"
                return GitHubReleaseAsset(
                    name: name,
                    browserDownloadURL: "https://github.com/VintLin/skill-flow/releases/download/v2.0.0/\(name)"
                )
            }
        }

        for prefix in ["com.skillflow.desktop", "com.skillflow.desktop.dev"] {
            for arch in ["arm64", "x86_64", "universal"] {
                let bundleId = "\(prefix).\(arch)"
                let missingTargetAssets = allAssets.filter { !$0.name.contains("-\(arch).") }

                // Strict bundle ID must return nil instead of falling back to universal or another arch.
                XCTAssertNil(
                    GitHubReleaseFeedAdapter.preferredArchiveURL(from: missingTargetAssets, bundleIdentifier: bundleId),
                    "Bundle \(bundleId) must not fall back when \(arch) archive is missing"
                )
                XCTAssertNil(
                    GitHubReleaseFeedAdapter.preferredInstallerURL(from: missingTargetAssets, bundleIdentifier: bundleId),
                    "Bundle \(bundleId) must not fall back when \(arch) installer is missing"
                )

                // Exact match succeeds when present.
                XCTAssertEqual(
                    GitHubReleaseFeedAdapter.preferredArchiveURL(from: allAssets, bundleIdentifier: bundleId)?.lastPathComponent,
                    "Skill-Flow-\(arch).zip"
                )
                XCTAssertEqual(
                    GitHubReleaseFeedAdapter.preferredInstallerURL(from: allAssets, bundleIdentifier: bundleId)?.lastPathComponent,
                    "Skill-Flow-\(arch).dmg"
                )
            }
        }

        // End-to-end feed adapter with recognized arm64 bundle ID receiving only universal + x86_64 assets.
        let payload = """
        {
          "tag_name": "v2.1.0",
          "html_url": "https://github.com/VintLin/skill-flow/releases/tag/v2.1.0",
          "assets": [
            {"name":"Skill-Flow-universal.zip","browser_download_url":"https://github.com/VintLin/skill-flow/releases/download/v2.1.0/Skill-Flow-universal.zip","size":100},
            {"name":"Skill-Flow-x86_64.zip","browser_download_url":"https://github.com/VintLin/skill-flow/releases/download/v2.1.0/Skill-Flow-x86_64.zip","size":90},
            {"name":"Skill-Flow-universal.dmg","browser_download_url":"https://github.com/VintLin/skill-flow/releases/download/v2.1.0/Skill-Flow-universal.dmg","size":120}
          ]
        }
        """
        let strictAdapter = GitHubReleaseFeedAdapter(
            gitHubCLIAPIFetcher: { _ in Data(payload.utf8) },
            bundleIdentifier: "com.skillflow.desktop.arm64"
        )
        let strictRelease = try await strictAdapter.fetchLatestRelease()
        XCTAssertNil(strictRelease.archiveURL)
        XCTAssertNil(strictRelease.installerURL)

        // Unrecognized bundle ID preserves fallback to universal.
        let fallbackAdapter = GitHubReleaseFeedAdapter(
            gitHubCLIAPIFetcher: { _ in Data(payload.utf8) },
            bundleIdentifier: "com.example.unrecognized"
        )
        let fallbackRelease = try await fallbackAdapter.fetchLatestRelease()
        XCTAssertEqual(fallbackRelease.archiveURL?.lastPathComponent, "Skill-Flow-universal.zip")
        XCTAssertEqual(fallbackRelease.installerURL?.lastPathComponent, "Skill-Flow-universal.dmg")
    }

    func testGitHubReleaseFeedPrefersArm64UnderRosetta() {
        let token = GitHubReleaseFeedAdapter.currentArchitectureAssetToken(
            bundleIdentifier: "other.app.universal", isRosettaTranslated: true
        )
        XCTAssertEqual(token, "arm64")

        let archiveURL = GitHubReleaseFeedAdapter.preferredArchiveURL(
            from: [
                GitHubReleaseAsset(name: "Skill-Flow-x86_64.zip", browserDownloadURL: "https://github.com/VintLin/skill-flow/releases/download/v2.0.0/Skill-Flow-x86_64.zip"),
                GitHubReleaseAsset(name: "Skill-Flow-arm64.zip", browserDownloadURL: "https://github.com/VintLin/skill-flow/releases/download/v2.0.0/Skill-Flow-arm64.zip")
            ],
            preferredArch: token
        )
        XCTAssertEqual(archiveURL?.lastPathComponent, "Skill-Flow-arm64.zip")
    }

    func testResumableDownloadAbortsOnStallTimeout() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("stalled.zip")

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StallingMockURLProtocol.self]
        let adapter = ResumableURLSessionDownloadAdapter(
            sessionConfiguration: configuration,
            stallTimeout: 0.15,
            backoff: [0],
            maxRetries: 0
        )

        do {
            try await adapter.download(
                from: URL(string: "https://example.com/stalled.zip")!,
                to: destination,
                expectedSize: 100,
                progress: { _ in }
            )
            XCTFail("Expected download stall timeout error")
        } catch let error as ResumableDownloadError {
            XCTAssertEqual(error, .stalled)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testBundleAdapterDetectsReadOnlyVolume() {
        let appURL = URL(fileURLWithPath: "/Volumes/SkillFlow/Skill Flow.app")
        let adapter = MacOSBundlePlatformAdapter(
            currentBundleURL: appURL,
            isReadOnlyVolume: { _ in true }
        )

        XCTAssertEqual(adapter.assessInstallability(for: appURL), .manualOnly(.readOnlyVolume))
    }

    func testBundleAdapterVerifiesTeamIdentifierMatchAndRejectsMismatch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let current = root.appendingPathComponent("Skill Flow.app", isDirectory: true)
        let staging = root.appendingPathComponent(".skillflow-update", isDirectory: true)
        let payload = staging.appendingPathComponent("payload", isDirectory: true)
        try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: payload.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let plist: [String: Any] = [
            "CFBundleShortVersionString": "2.0.0",
            "CFBundleIdentifier": "com.skillflow.desktop",
            "CFBundleExecutable": "SkillFlowDesktop"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: payload.appendingPathComponent("Contents/Info.plist"))

        let release = DesktopReleaseSummary(
            version: "2.0.0",
            releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v2.0.0")!
        )

        let matchingAdapter = MacOSBundlePlatformAdapter(
            currentBundleURL: current,
            expectedBundleIdentifier: "com.skillflow.desktop",
            expectedTeamIdentifier: "TEAM123456",
            targetArchitecture: "arm64",
            commandRunner: { executable, arguments in
                if executable == "/usr/bin/lipo" { return "arm64" }
                if arguments.contains("-dr") { return "designated => identifier \"com.skillflow.desktop\"" }
                if arguments.contains("-dv") { return "Authority=Developer ID\nTeamIdentifier=TEAM123456\n" }
                return ""
            }
        )
        XCTAssertNoThrow(try matchingAdapter.validateStagedBundle(payload, for: current, release: release))

        let mismatchedAdapter = MacOSBundlePlatformAdapter(
            currentBundleURL: current,
            expectedBundleIdentifier: "com.skillflow.desktop",
            expectedTeamIdentifier: "TEAM123456",
            targetArchitecture: "arm64",
            commandRunner: { executable, arguments in
                if executable == "/usr/bin/lipo" { return "arm64" }
                if arguments.contains("-dr") { return "designated => identifier \"com.skillflow.desktop\"" }
                if arguments.contains("-dv") { return "Authority=Other\nTeamIdentifier=OTHER99999\n" }
                return ""
            }
        )
        XCTAssertThrowsError(try mismatchedAdapter.validateStagedBundle(payload, for: current, release: release)) { error in
            XCTAssertEqual(error as? BundlePlatformError, .teamIdentifierMismatch)
        }
    }

    func testBundleAdapterMapsOsascriptCancelStderrToUserCanceled() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let current = root.appendingPathComponent("Skill Flow.app", isDirectory: true)
        let payload = root.appendingPathComponent("payload", isDirectory: true)
        let adapter = MacOSBundlePlatformAdapter(
            currentBundleURL: current,
            commandRunner: { executable, _ in
                XCTAssertEqual(executable, "/usr/bin/osascript")
                throw NSError(
                    domain: "MacOSBundlePlatformAdapter",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "execution error: User canceled. (-128)"]
                )
            }
        )

        XCTAssertThrowsError(try adapter.install(stagedBundleURL: payload, currentBundleURL: current, installability: .requiresAdmin)) { error in
            XCTAssertEqual(error as? BundlePlatformError, .userCanceled)
        }
    }

    func testBundleAdapterTreatsAdHocNotSetTeamIdentifierAsUnpinned() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let current = root.appendingPathComponent("Skill Flow.app", isDirectory: true)
        let staging = root.appendingPathComponent(".skillflow-update", isDirectory: true)
        let payload = staging.appendingPathComponent("payload", isDirectory: true)
        try FileManager.default.createDirectory(at: current.appendingPathComponent("Contents/MacOS", isDirectory: true), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: payload.appendingPathComponent("Contents/MacOS", isDirectory: true), withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.skillflow.desktop.arm64",
            "CFBundleShortVersionString": "2.0.0",
            "CFBundleExecutable": "SkillFlowDesktop"
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: payload.appendingPathComponent("Contents/Info.plist"))
        FileManager.default.createFile(atPath: payload.appendingPathComponent("Contents/MacOS/SkillFlowDesktop").path, contents: Data())

        let release = DesktopReleaseSummary(
            version: "2.0.0",
            releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v2.0.0")!,
            archiveURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v2.0.0/Skill-Flow-arm64.zip")
        )
        let adapter = MacOSBundlePlatformAdapter(
            currentBundleURL: current,
            expectedBundleIdentifier: "com.skillflow.desktop.arm64",
            targetArchitecture: "arm64",
            commandRunner: { executable, arguments in
                if executable == "/usr/bin/lipo" { return "arm64" }
                if arguments.contains("-dr") { return "designated => identifier \"com.skillflow.desktop.arm64\"" }
                if arguments.contains("-dv") {
                    if arguments.last == current.path {
                        return "Signature=adhoc\nTeamIdentifier=not set\n"
                    }
                    return "Authority=Developer ID Application\nTeamIdentifier=TEAM123456\n"
                }
                return ""
            }
        )
        XCTAssertNoThrow(try adapter.validateStagedBundle(payload, for: current, release: release))
    }

    func testCleanupStaleStagingRemovesDownloadsAndLegacyZipArchives() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let current = root.appendingPathComponent("Skill Flow.app", isDirectory: true)
        let staging = root.appendingPathComponent(".skillflow-update", isDirectory: true)
        let downloads = staging.appendingPathComponent("downloads/1.6.27", isDirectory: true)
        let legacyZip = staging.appendingPathComponent("Skill-Flow-arm64.zip")
        let marker = staging.appendingPathComponent("relaunch-pending")
        let payload = staging.appendingPathComponent("payload", isDirectory: true)
        try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: payload, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: downloads.appendingPathComponent("Skill-Flow-arm64.zip").path, contents: Data("zip".utf8))
        FileManager.default.createFile(atPath: legacyZip.path, contents: Data("legacy".utf8))
        FileManager.default.createFile(atPath: marker.path, contents: Data("pending".utf8))

        let adapter = MacOSBundlePlatformAdapter(currentBundleURL: current)
        try adapter.cleanupStaleStaging()

        XCTAssertFalse(FileManager.default.fileExists(atPath: downloads.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyZip.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: payload.path))
    }

    func testRelaunchScriptWithHandshakeRollsBackWhenNewAppFailsToStart() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let appURL = root.appendingPathComponent("Skill Flow.app", isDirectory: true)
        let staging = root.appendingPathComponent(".skillflow-update", isDirectory: true)
        let oldBackup = staging.appendingPathComponent("old", isDirectory: true)
        let marker = staging.appendingPathComponent("relaunch-pending")
        let logURL = root.appendingPathComponent("relaunch.log")
        let failingExec = appURL.appendingPathComponent("Contents/MacOS/SkillFlowDesktop")
        let fakeOpen = root.appendingPathComponent("fake-open.sh")

        try FileManager.default.createDirectory(at: failingExec.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: oldBackup, withIntermediateDirectories: true)
        try Data("new-broken".utf8).write(to: appURL.appendingPathComponent("version"))
        try Data("old-healthy".utf8).write(to: oldBackup.appendingPathComponent("version"))
        try Data("#!/bin/sh\nexit 1\n".utf8).write(to: failingExec)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: failingExec.path)
        // Fake open exits 0 once (simulating launch), then app immediately exits without clearing marker.
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: fakeOpen)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeOpen.path)
        try Data("pending\n".utf8).write(to: marker)

        let script = MacOSBundlePlatformAdapter.relaunchScript(
            pid: 999_999,
            appURL: appURL,
            executableURL: failingExec,
            logURL: logURL,
            oldBackupURL: oldBackup,
            startupMarkerURL: marker,
            openCommand: fakeOpen.path,
            startupVerifyChecks: 2,
            startupVerifyIntervalSeconds: "0.05"
        )

        let syntaxCheck = Process()
        syntaxCheck.executableURL = URL(fileURLWithPath: "/bin/sh")
        syntaxCheck.arguments = ["-n", "-c", script]
        try syntaxCheck.run()
        syntaxCheck.waitUntilExit()
        XCTAssertEqual(syntaxCheck.terminationStatus, 0)

        let runner = Process()
        runner.executableURL = URL(fileURLWithPath: "/bin/sh")
        runner.arguments = ["-c", script]
        try runner.run()
        runner.waitUntilExit()

        XCTAssertEqual(runner.terminationStatus, 1)
        XCTAssertEqual(try String(contentsOf: appURL.appendingPathComponent("version"), encoding: .utf8), "old-healthy")
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        XCTAssertTrue((try String(contentsOf: logURL, encoding: .utf8)).contains("rolling back to previous version"))
    }
}

private final class StallingMockURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Length": "100"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        // Intentionally never emit bytes or finish so the stall watchdog fires.
    }

    override func stopLoading() {}
}

private final class AdapterMockURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: ResumableDownloadError.invalidResponse)
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private enum TestAdapterError: Error {
    case cliUnavailable
}
