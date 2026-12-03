import Foundation

struct GitHubReleaseFeedAdapter: ReleaseFeedAdapter {
    private let checker: DesktopGitHubUpdateChecker

    init(
        session: URLSession = .shared,
        gitHubCLIAPIFetcher: (@Sendable (String) async throws -> Data)? = nil
    ) {
        self.checker = DesktopGitHubUpdateChecker(
            session: session,
            gitHubCLIAPIFetcher: gitHubCLIAPIFetcher ?? Self.fetchWithGitHubCLI
        )
    }

    init(
        session: URLSession = .shared,
        gitHubCLIReleaseFetcher: (@Sendable () async throws -> Data)?
    ) {
        self.checker = DesktopGitHubUpdateChecker(session: session, gitHubCLIReleaseFetcher: gitHubCLIReleaseFetcher)
    }

    func fetchLatestRelease() async throws -> DesktopReleaseSummary {
        DesktopReleaseSummary(try await checker.fetchLatestRelease())
    }

    func fetchReleaseHistory() async throws -> [DesktopReleaseSummary] {
        try await checker.fetchReleaseHistory().map(DesktopReleaseSummary.init)
    }
}

private extension GitHubReleaseFeedAdapter {
    static func fetchWithGitHubCLI(_ path: String) async throws -> Data {
        try await Task.detached(priority: .utility) {
            guard let executable = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"]
                .first(where: FileManager.default.isExecutableFile(atPath:)) else {
                throw DesktopUpdateCheckError.invalidResponse
            }
            return try DesktopGitHubUpdateChecker.runCLIProcess(executable: executable, arguments: ["api", path])
        }.value
    }
}
