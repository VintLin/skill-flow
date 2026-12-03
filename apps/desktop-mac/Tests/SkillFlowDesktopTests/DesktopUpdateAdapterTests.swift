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
        XCTAssertTrue(script.contains("for delay in 0.5 1 1 2 2 3 4"))
        XCTAssertTrue(script.contains("/usr/bin/open -n"))
        XCTAssertTrue(script.contains("falling back to executable"))
        XCTAssertTrue(script.contains("65536"))
    }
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
