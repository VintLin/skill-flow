import Foundation

struct DesktopReleaseNotesAggregator: Sendable {
    func aggregate(_ releases: [DesktopReleaseSummary], currentVersion: String) -> String {
        aggregate(releases: releases, currentVersion: currentVersion)
    }

    func aggregate(releases: [DesktopReleaseSummary], currentVersion: String) -> String {
        let newer = releases
            .filter { SemVer($0.version).map { $0 > (SemVer(currentVersion) ?? .zero) } ?? true }
            .sorted { lhs, rhs in
                if let left = SemVer(lhs.version), let right = SemVer(rhs.version) {
                    return left > right
                }
                return lhs.version.localizedStandardCompare(rhs.version) == .orderedDescending
            }

        guard !newer.isEmpty else { return "" }
        if newer.count == 1, let notes = normalizedRawNotes(newer[0].notes) {
            return notes
        }

        var sections: [String: [(version: String, item: String)]] = [:]
        var sectionOrder: [String] = []
        var rawItems: [(version: String, item: String)] = []
        for release in newer {
            let parsed = parseSections(release.notes)
            if parsed.isEmpty {
                rawItems.append(contentsOf: bulletItems(release.notes).map { (release.version, $0) })
            } else {
                for (section, items) in parsed {
                    if !sectionOrder.contains(section) { sectionOrder.append(section) }
                    sections[section, default: []].append(contentsOf: items.map { (release.version, $0) })
                }
            }
        }

        guard !sections.isEmpty || !rawItems.isEmpty else {
            return newer.compactMap { normalizedRawNotes($0.notes) }.joined(separator: "\n\n")
        }

        var output: [String] = []
        for section in sectionOrder {
            guard let items = sections[section], !items.isEmpty else { continue }
            output.append("## \(section)\n" + items.map { "- [\($0.version)] \($0.item)" }.joined(separator: "\n"))
        }
        if !rawItems.isEmpty {
            output.append("## Changes\n" + rawItems.map { "- [\($0.version)] \($0.item)" }.joined(separator: "\n"))
        }
        return output.joined(separator: "\n\n")
    }

    private func parseSections(_ notes: String) -> [String: [String]] {
        var result: [String: [String]] = [:]
        var currentSection: String?
        for line in notes.split(whereSeparator: \.isNewline).map(String.init) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                let title = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
                if !title.isEmpty {
                    currentSection = title
                    if result[title] == nil { result[title] = [] }
                }
            } else if let currentSection, let item = bulletItem(trimmed) {
                result[currentSection, default: []].append(item)
            } else if currentSection == nil, let item = bulletItem(trimmed) {
                result["Changes", default: []].append(item)
            }
        }
        return result
    }

    private func bulletItems(_ notes: String) -> [String] {
        notes.split(whereSeparator: \.isNewline).compactMap { bulletItem(String($0).trimmingCharacters(in: .whitespaces)) }
    }

    private func bulletItem(_ line: String) -> String? {
        guard line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") else { return nil }
        return String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
    }

    private func normalizedRawNotes(_ notes: String) -> String? {
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

private struct SemVer: Comparable, Sendable {
    static let zero = SemVer(major: 0, minor: 0, patch: 0, prerelease: [])
    let major: Int
    let minor: Int
    let patch: Int
    let prerelease: [String]

    init?( _ raw: String) {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("v") || value.hasPrefix("V") { value.removeFirst() }
        let parts = value.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)[0]
            .split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let numbers = parts[0].split(separator: ".")
        guard numbers.count == 3,
              let major = Int(numbers[0]), let minor = Int(numbers[1]), let patch = Int(numbers[2]) else {
            return nil
        }
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = parts.count == 2 ? parts[1].split(separator: ".").map(String.init) : []
    }

    private init(major: Int, minor: Int, patch: Int, prerelease: [String]) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    static func < (lhs: SemVer, rhs: SemVer) -> Bool {
        let numbers = [(lhs.major, rhs.major), (lhs.minor, rhs.minor), (lhs.patch, rhs.patch)]
        for (left, right) in numbers where left != right { return left < right }
        if lhs.prerelease.isEmpty != rhs.prerelease.isEmpty { return !lhs.prerelease.isEmpty }
        for (left, right) in zip(lhs.prerelease, rhs.prerelease) where left != right {
            if let leftNumber = Int(left), let rightNumber = Int(right) { return leftNumber < rightNumber }
            if let _ = Int(left) { return true }
            if let _ = Int(right) { return false }
            return left < right
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }
}
