import Foundation

#if canImport(Darwin)
import Darwin
#endif

struct GitHubReleaseFeedAdapter: ReleaseFeedAdapter {
    struct ArchitecturePreference: Equatable, Sendable {
        let token: String
        let strictMatch: Bool
    }

    private let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/VintLin/skill-flow/releases/latest")!
    private let releasesAPIURL = URL(string: "https://api.github.com/repos/VintLin/skill-flow/releases?per_page=100")!
    private let session: URLSession
    private let gitHubCLIAPIFetcher: (@Sendable (String) async throws -> Data)?
    private let preferredArchToken: String
    private let strictArchMatch: Bool

    init(
        session: URLSession = .shared,
        gitHubCLIAPIFetcher: (@Sendable (String) async throws -> Data)? = Self.fetchWithGitHubCLI,
        preferredArchToken: String? = nil,
        strictArchMatch: Bool? = nil,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) {
        self.session = session
        self.gitHubCLIAPIFetcher = gitHubCLIAPIFetcher
        let resolved = Self.currentArchitecturePreference(bundleIdentifier: bundleIdentifier)
        self.preferredArchToken = preferredArchToken ?? resolved.token
        self.strictArchMatch = strictArchMatch ?? (preferredArchToken == nil ? resolved.strictMatch : false)
    }

    init(
        session: URLSession = .shared,
        gitHubCLIReleaseFetcher: (@Sendable () async throws -> Data)?,
        preferredArchToken: String? = nil,
        strictArchMatch: Bool? = nil,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) {
        self.session = session
        if let gitHubCLIReleaseFetcher {
            self.gitHubCLIAPIFetcher = { _ in try await gitHubCLIReleaseFetcher() }
        } else {
            self.gitHubCLIAPIFetcher = nil
        }
        let resolved = Self.currentArchitecturePreference(bundleIdentifier: bundleIdentifier)
        self.preferredArchToken = preferredArchToken ?? resolved.token
        self.strictArchMatch = strictArchMatch ?? (preferredArchToken == nil ? resolved.strictMatch : false)
    }

    func fetchLatestRelease() async throws -> DesktopReleaseSummary {
        if let gitHubCLIAPIFetcher,
           let data = try? await gitHubCLIAPIFetcher("repos/VintLin/skill-flow/releases/latest"),
           let release = try? Self.releaseSummary(
               from: data,
               preferredArch: preferredArchToken,
               strictMatch: strictArchMatch
           ) {
            return release
        }

        var request = URLRequest(url: latestReleaseAPIURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse, (200..<300).contains(httpResponse.statusCode) else {
            throw DesktopUpdateCheckError.invalidResponse
        }

        return try Self.releaseSummary(
            from: data,
            preferredArch: preferredArchToken,
            strictMatch: strictArchMatch
        )
    }

    func fetchReleaseHistory() async throws -> [DesktopReleaseSummary] {
        if let gitHubCLIAPIFetcher,
           let data = try? await gitHubCLIAPIFetcher("repos/VintLin/skill-flow/releases?per_page=100"),
           let releases = try? Self.releaseHistory(
               from: data,
               preferredArch: preferredArchToken,
               strictMatch: strictArchMatch
           ) {
            return releases
        }

        var request = URLRequest(url: releasesAPIURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse, (200..<300).contains(httpResponse.statusCode) else {
            throw DesktopUpdateCheckError.invalidResponse
        }

        return try Self.releaseHistory(
            from: data,
            preferredArch: preferredArchToken,
            strictMatch: strictArchMatch
        )
    }

    static func normalizedVersion(_ rawValue: String) -> String {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    static func preferredInstallerURL(
        from assets: [GitHubReleaseAsset],
        preferredArch: String? = nil,
        strictMatch: Bool? = nil,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) -> URL? {
        let resolved = currentArchitecturePreference(bundleIdentifier: bundleIdentifier)
        let arch = preferredArch ?? resolved.token
        let strict = strictMatch ?? (preferredArch == nil ? resolved.strictMatch : false)
        return preferredAsset(from: assets, suffix: ".dmg", preferredArch: arch, strictMatch: strict)?.url
    }

    static func preferredArchiveURL(
        from assets: [GitHubReleaseAsset],
        preferredArch: String? = nil,
        strictMatch: Bool? = nil,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) -> URL? {
        let resolved = currentArchitecturePreference(bundleIdentifier: bundleIdentifier)
        let arch = preferredArch ?? resolved.token
        let strict = strictMatch ?? (preferredArch == nil ? resolved.strictMatch : false)
        return preferredAsset(from: assets, suffix: ".zip", preferredArch: arch, strictMatch: strict)?.url
    }

    static func checksumURL(from assets: [GitHubReleaseAsset]) -> URL? {
        guard let asset = assets.first(where: { $0.name.lowercased() == "sha256.txt" }),
              let url = URL(string: asset.browserDownloadURL),
              isAllowedAssetURL(url, assetName: asset.name) else {
            return nil
        }
        return url
    }

    static func currentArchitecturePreference(
        bundleIdentifier: String? = Bundle.main.bundleIdentifier,
        isRosettaTranslated: Bool? = nil
    ) -> ArchitecturePreference {
        // The installer checks the bundle ID, even when another slice can run on this Mac.
        for token in ["universal", "arm64", "x86_64"] {
            if bundleIdentifier == "com.skillflow.desktop.\(token)" ||
                bundleIdentifier == "com.skillflow.desktop.dev.\(token)" {
                return ArchitecturePreference(token: token, strictMatch: true)
            }
        }
        if isRosettaTranslated == true {
            return ArchitecturePreference(token: "arm64", strictMatch: false)
        }
        #if arch(x86_64)
        if isRosettaTranslated == nil {
            var translated: Int32 = 0
            var size = MemoryLayout<Int32>.size
            if sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0) == 0, translated == 1 {
                return ArchitecturePreference(token: "arm64", strictMatch: false)
            }
        }
        return ArchitecturePreference(token: "x86_64", strictMatch: false)
        #elseif arch(arm64)
        return ArchitecturePreference(token: "arm64", strictMatch: false)
        #else
        return ArchitecturePreference(token: "universal", strictMatch: false)
        #endif
    }

    static func currentArchitectureAssetToken(
        bundleIdentifier: String? = Bundle.main.bundleIdentifier,
        isRosettaTranslated: Bool? = nil
    ) -> String {
        currentArchitecturePreference(
            bundleIdentifier: bundleIdentifier,
            isRosettaTranslated: isRosettaTranslated
        ).token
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

    private static func preferredAsset(
        from assets: [GitHubReleaseAsset],
        suffix: String,
        preferredArch: String,
        strictMatch: Bool
    ) -> (asset: GitHubReleaseAsset, url: URL)? {
        let matchingAssets = assets.filter { $0.name.lowercased().hasSuffix(suffix) }
        let exactAsset = matchingAssets.first { $0.name.lowercased() == "skill-flow-\(preferredArch)\(suffix)" }
        let preferredAsset: GitHubReleaseAsset?
        if let exactAsset {
            preferredAsset = exactAsset
        } else if strictMatch || preferredArch == "universal" {
            preferredAsset = nil
        } else {
            preferredAsset = matchingAssets.first { $0.name.localizedCaseInsensitiveContains("universal") }
        }
        guard let preferredAsset,
              let url = URL(string: preferredAsset.browserDownloadURL),
              isAllowedAssetURL(url, assetName: preferredAsset.name) else {
            return nil
        }
        return (preferredAsset, url)
    }

    private static func releaseHistory(
        from data: Data,
        preferredArch: String,
        strictMatch: Bool
    ) throws -> [DesktopReleaseSummary] {
        try JSONDecoder().decode([GitHubReleasePayload].self, from: data)
            .filter { !($0.draft ?? false) && !($0.prerelease ?? false) }
            .map { try releaseSummary(from: $0, preferredArch: preferredArch, strictMatch: strictMatch) }
    }

    private static func releaseSummary(
        from data: Data,
        preferredArch: String,
        strictMatch: Bool
    ) throws -> DesktopReleaseSummary {
        try releaseSummary(
            from: JSONDecoder().decode(GitHubReleasePayload.self, from: data),
            preferredArch: preferredArch,
            strictMatch: strictMatch
        )
    }

    private static func releaseSummary(
        from payload: GitHubReleasePayload,
        preferredArch: String,
        strictMatch: Bool
    ) throws -> DesktopReleaseSummary {
        guard let releaseURL = URL(string: payload.htmlURL),
              isAllowedReleaseURL(releaseURL) else {
            throw DesktopUpdateCheckError.invalidReleaseURL
        }

        let archive = preferredAsset(
            from: payload.assets,
            suffix: ".zip",
            preferredArch: preferredArch,
            strictMatch: strictMatch
        )
        return DesktopReleaseSummary(
            version: normalizedVersion(payload.tagName),
            releaseURL: releaseURL,
            archiveURL: archive?.url,
            installerURL: preferredInstallerURL(
                from: payload.assets,
                preferredArch: preferredArch,
                strictMatch: strictMatch
            ),
            checksumURL: checksumURL(from: payload.assets),
            publishedAt: payload.publishedAt.flatMap { ISO8601DateFormatter().date(from: $0) },
            notes: payload.body ?? "",
            assetSize: archive?.asset.size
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

    static func isAllowedReleaseURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com",
              url.user == nil,
              url.password == nil,
              url.port == nil,
              !url.pathComponents.contains("..") else {
            return false
        }
        let standardizedPath = url.standardized.path
        return standardizedPath == "/VintLin/skill-flow/releases"
            || standardizedPath.hasPrefix("/VintLin/skill-flow/releases/")
    }

    static func isAllowedAssetURL(_ url: URL, assetName: String) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com",
              url.user == nil,
              url.password == nil,
              url.port == nil,
              !url.pathComponents.contains(".."),
              !assetName.isEmpty,
              !assetName.contains("/"),
              !assetName.contains("..") else {
            return false
        }
        let components = url.standardized.pathComponents
        guard components.count == 7,
              components[0] == "/",
              components[1] == "VintLin",
              components[2] == "skill-flow",
              components[3] == "releases",
              components[4] == "download",
              !components[5].isEmpty,
              components[5] != ".",
              components[5] != "..",
              components[6] == assetName else {
            return false
        }
        return true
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
