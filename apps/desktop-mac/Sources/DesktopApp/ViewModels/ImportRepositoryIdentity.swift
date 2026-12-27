import Foundation

enum ImportRepositoryIdentity {
    private static let sshGitHubRegex = try? NSRegularExpression(
        pattern: #"^git@github\.com:([a-z0-9](?:[a-z0-9-]*[a-z0-9])?)/([a-z0-9._-]+)/?$"#,
        options: []
    )
    private static let shorthandGitHubRegex = try? NSRegularExpression(
        pattern: #"^([a-z0-9](?:[a-z0-9-]*[a-z0-9])?)/([a-z0-9._-]+)/?$"#,
        options: []
    )
    private static let ownerRegex = try? NSRegularExpression(
        pattern: #"^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$"#,
        options: []
    )
    private static let repoRegex = try? NSRegularExpression(
        pattern: #"^[a-z0-9][a-z0-9._-]*$"#,
        options: []
    )
    private static let reservedOwners: Set<String> = [
        ".", "..", "app", "apps", "build", "dist", "doc", "docs",
        "package", "packages", "script", "scripts", "source", "sources",
        "src", "test", "tests"
    ]

    static func normalizedGitHubRepo(_ value: String?) -> String? {
        let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        let lowered = trimmed.lowercased()

        if lowered.hasPrefix("https://github.com/"),
           let components = URLComponents(string: lowered),
           components.scheme == "https",
           components.host == "github.com",
           components.query == nil,
           components.fragment == nil {
            let pathParts = components.path.split(separator: "/").map(String.init)
            if pathParts.count == 2,
               let urlRepo = normalizedRepo(owner: pathParts[0], repo: pathParts[1], rejectsReservedOwner: false) {
                return urlRepo
            }
        }

        if lowered.hasPrefix("git@github.com:"),
           let sshRepo = normalizedRegexGitHubRepo(
               lowered,
               regex: sshGitHubRegex,
               rejectsReservedOwner: false
           ) {
            return sshRepo
        }

        if lowered.contains("/"),
           !lowered.contains("://"),
           let shorthandRepo = normalizedRegexGitHubRepo(
               lowered,
               regex: shorthandGitHubRegex,
               rejectsReservedOwner: true
           ) {
            return shorthandRepo
        }

        return nil
    }

    static func importRecommendationAlias(_ repo: String) -> String {
        switch repo {
        case "anthropic/skills":
            return "anthropics/skills"
        default:
            return repo
        }
    }

    private static func normalizedRegexGitHubRepo(
        _ lowered: String,
        regex: NSRegularExpression?,
        rejectsReservedOwner: Bool
    ) -> String? {
        guard let regex else {
            return nil
        }

        let range = NSRange(lowered.startIndex..<lowered.endIndex, in: lowered)
        guard let match = regex.firstMatch(in: lowered, options: [], range: range),
              let ownerRange = Range(match.range(at: 1), in: lowered),
              let repoRange = Range(match.range(at: 2), in: lowered) else {
            return nil
        }

        return normalizedRepo(
            owner: String(lowered[ownerRange]),
            repo: String(lowered[repoRange]),
            rejectsReservedOwner: rejectsReservedOwner
        )
    }

    private static func normalizedRepo(owner: String, repo rawRepo: String, rejectsReservedOwner: Bool) -> String? {
        let repo = rawRepo.hasSuffix(".git") ? String(rawRepo.dropLast(4)) : rawRepo
        guard !owner.isEmpty,
              owner.count <= 39,
              matches(owner, regex: ownerRegex),
              (!rejectsReservedOwner || !reservedOwners.contains(owner)),
              !repo.isEmpty,
              repo != ".",
              repo != "..",
              matches(repo, regex: repoRegex) else {
            return nil
        }

        return importRecommendationAlias("\(owner)/\(repo)")
    }

    private static func matches(_ text: String, regex: NSRegularExpression?) -> Bool {
        guard let regex else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }
}
