import Foundation

struct DesktopReleaseInfo: Equatable, Sendable {
    let version: String
    let releaseURL: URL
    let installerURL: URL?
    let archiveURL: URL?
    let checksumURL: URL?
    let publishedAt: Date?
    let notes: String
    let assetSize: Int64?

    init(
        version: String,
        releaseURL: URL,
        installerURL: URL? = nil,
        archiveURL: URL? = nil,
        checksumURL: URL? = nil,
        publishedAt: Date? = nil,
        notes: String = "",
        assetSize: Int64? = nil
    ) {
        self.version = version
        self.releaseURL = releaseURL
        self.installerURL = installerURL
        self.archiveURL = archiveURL
        self.checksumURL = checksumURL
        self.publishedAt = publishedAt
        self.notes = notes
        self.assetSize = assetSize
    }
}

protocol DesktopUpdateChecking: Sendable {
    func fetchLatestRelease() async throws -> DesktopReleaseInfo
    func fetchReleaseHistory() async throws -> [DesktopReleaseInfo]
}

extension DesktopUpdateChecking {
    func fetchReleaseHistory() async throws -> [DesktopReleaseInfo] {
        [try await fetchLatestRelease()]
    }
}

struct DesktopGitHubUpdateChecker: DesktopUpdateChecking {
    private let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/VintLin/skill-flow/releases/latest")!
    private let releasesAPIURL = URL(string: "https://api.github.com/repos/VintLin/skill-flow/releases?per_page=100")!
    private let session: URLSession
    private let gitHubCLIAPIFetcher: (@Sendable (String) async throws -> Data)?

    init(
        session: URLSession = .shared,
        gitHubCLIAPIFetcher: (@Sendable (String) async throws -> Data)? = Self.fetchWithGitHubCLI
    ) {
        self.session = session
        self.gitHubCLIAPIFetcher = gitHubCLIAPIFetcher
    }

    init(
        session: URLSession = .shared,
        gitHubCLIReleaseFetcher: (@Sendable () async throws -> Data)?
    ) {
        self.session = session
        if let gitHubCLIReleaseFetcher {
            self.gitHubCLIAPIFetcher = { _ in try await gitHubCLIReleaseFetcher() }
        } else {
            self.gitHubCLIAPIFetcher = nil
        }
    }

    func fetchLatestRelease() async throws -> DesktopReleaseInfo {
        if let gitHubCLIAPIFetcher,
           let data = try? await gitHubCLIAPIFetcher("repos/VintLin/skill-flow/releases/latest"),
           let release = try? Self.releaseInfo(from: data) {
            return release
        }

        var request = URLRequest(url: latestReleaseAPIURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse, (200..<300).contains(httpResponse.statusCode) else {
            throw DesktopUpdateCheckError.invalidResponse
        }

        return try Self.releaseInfo(from: data)
    }

    func fetchReleaseHistory() async throws -> [DesktopReleaseInfo] {
        if let gitHubCLIAPIFetcher,
           let data = try? await gitHubCLIAPIFetcher("repos/VintLin/skill-flow/releases?per_page=100"),
           let releases = try? Self.releaseHistory(from: data) {
            return releases
        }

        var request = URLRequest(url: releasesAPIURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse, (200..<300).contains(httpResponse.statusCode) else {
            throw DesktopUpdateCheckError.invalidResponse
        }

        return try Self.releaseHistory(from: data)
    }

    static func normalizedVersion(_ rawValue: String) -> String {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    static func preferredInstallerURL(from assets: [GitHubReleaseAsset]) -> URL? {
        preferredAssetURL(from: assets, suffix: ".dmg")
    }

    static func preferredArchiveURL(from assets: [GitHubReleaseAsset]) -> URL? {
        preferredAssetURL(from: assets, suffix: ".zip")
    }

    static func checksumURL(from assets: [GitHubReleaseAsset]) -> URL? {
        guard let asset = assets.first(where: { $0.name.lowercased() == "sha256.txt" }),
              let url = URL(string: asset.browserDownloadURL),
              isAllowedAssetURL(url, assetName: asset.name) else {
            return nil
        }
        return url
    }

    private static func preferredAssetURL(from assets: [GitHubReleaseAsset], suffix: String) -> URL? {
        let matchingAssets = assets.filter { $0.name.lowercased().hasSuffix(suffix) }
        let preferredArch = currentArchitectureAssetToken()
        let preferredAsset = matchingAssets.first { $0.name.localizedCaseInsensitiveContains(preferredArch) }
            ?? matchingAssets.first { $0.name.localizedCaseInsensitiveContains("universal") }
            ?? matchingAssets.first
        guard let preferredAsset,
              let url = URL(string: preferredAsset.browserDownloadURL),
              isAllowedAssetURL(url, assetName: preferredAsset.name) else {
            return nil
        }
        return url
    }

    private static func releaseHistory(from data: Data) throws -> [DesktopReleaseInfo] {
        try JSONDecoder().decode([GitHubReleasePayload].self, from: data)
            .filter { !($0.draft ?? false) && !($0.prerelease ?? false) }
            .map(Self.releaseInfo(from:))
    }

    private static func releaseInfo(from data: Data) throws -> DesktopReleaseInfo {
        try releaseInfo(from: JSONDecoder().decode(GitHubReleasePayload.self, from: data))
    }

    private static func releaseInfo(from payload: GitHubReleasePayload) throws -> DesktopReleaseInfo {
        guard let releaseURL = URL(string: payload.htmlURL),
              isAllowedReleaseURL(releaseURL) else {
            throw DesktopUpdateCheckError.invalidReleaseURL
        }

        return DesktopReleaseInfo(
            version: normalizedVersion(payload.tagName),
            releaseURL: releaseURL,
            installerURL: preferredInstallerURL(from: payload.assets),
            archiveURL: preferredArchiveURL(from: payload.assets),
            checksumURL: checksumURL(from: payload.assets),
            publishedAt: payload.publishedAt.flatMap { ISO8601DateFormatter().date(from: $0) },
            notes: payload.body ?? "",
            assetSize: payload.assets.first(where: { $0.browserDownloadURL == Self.preferredArchiveURL(from: payload.assets)?.absoluteString })?.size
        )
    }

    private static func fetchWithGitHubCLI(apiPath: String) async throws -> Data {
        guard let executable = resolveGitHubCLIExecutable() else {
            throw DesktopUpdateCheckError.invalidResponse
        }
        return try await Task.detached(priority: .utility) {
            try runCLIProcess(executable: executable, arguments: ["api", apiPath])
        }.value
    }

    static func runCLIProcess(executable: String, arguments: [String]) throws -> Data {
        let process = Process()
        let outputPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = outputPipe
        process.standardError = FileHandle.nullDevice

        try process.run()
        // Drain stdout before waitUntilExit so responses larger than the 64KB pipe buffer cannot deadlock.
        let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0, !data.isEmpty else {
            throw DesktopUpdateCheckError.invalidResponse
        }
        return data
    }

    private static func resolveGitHubCLIExecutable(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)
    ) -> String? {
        var candidates = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"]
        if let path = environment["PATH"] {
            candidates.append(contentsOf: path.split(separator: ":").map { "\($0)/gh" })
        }
        return candidates.first { isExecutable($0) }
    }

    private static func isAllowedReleaseURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com" else {
            return false
        }
        return url.path.hasPrefix("/VintLin/skill-flow/releases")
    }

    private static func isAllowedAssetURL(_ url: URL, assetName: String) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com",
              url.path.hasPrefix("/VintLin/skill-flow/releases/download/"),
              !assetName.isEmpty,
              url.lastPathComponent == assetName else {
            return false
        }
        return true
    }

    private static func currentArchitectureAssetToken() -> String {
        #if arch(x86_64)
        var translated: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0) == 0, translated == 1 {
            return "arm64"
        }
        #endif
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "universal"
        #endif
    }
}

struct GitHubReleasePayload: Decodable {
    let tagName: String
    let htmlURL: String
    let assets: [GitHubReleaseAsset]
    let publishedAt: String?
    let body: String?
    let draft: Bool?
    let prerelease: Bool?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case assets
        case publishedAt = "published_at"
        case body
        case draft
        case prerelease
    }
}

struct GitHubReleaseAsset: Decodable, Equatable {
    let name: String
    let browserDownloadURL: String
    let size: Int64?

    init(name: String, browserDownloadURL: String, size: Int64? = nil) {
        self.name = name
        self.browserDownloadURL = browserDownloadURL
        self.size = size
    }

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case size
    }
}

enum DesktopUpdateCheckError: LocalizedError, Equatable {
    case invalidResponse
    case invalidReleaseURL

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Invalid latest release response."
        case .invalidReleaseURL:
            return "Latest release URL is invalid."
        }
    }
}
