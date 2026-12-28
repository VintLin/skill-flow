import Foundation
import Yams

enum DetailDocumentParser {
    static func parse(_ content: String) -> (metadata: [MetadataEntry], body: String) {
        let normalized = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = normalized.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespacesAndNewlines) == "---" else {
            return ([], normalized)
        }
        guard let closingIndex = lines.dropFirst().firstIndex(where: {
            $0.trimmingCharacters(in: .whitespacesAndNewlines) == "---"
        }) else {
            return ([], normalized)
        }

        let frontMatterText = Array(lines[1..<closingIndex]).joined(separator: "\n")
        let bodyLines = closingIndex + 1 < lines.count ? Array(lines[(closingIndex + 1)...]) : []
        return (
            parseFrontmatterEntries(frontMatterText),
            bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    static func compose(metadata: [MetadataEntry], body: String) -> String {
        guard !metadata.isEmpty else { return body }
        let frontmatterLines = metadata.map { entry in
            "\(entry.key): \(yamlScalar(entry.value))"
        }
        let frontmatter = (["---"] + frontmatterLines + ["---"]).joined(separator: "\n")
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedBody.isEmpty {
            return frontmatter
        }
        return "\(frontmatter)\n\n\(body)"
    }

    static func parseTranslatedDocument(
        _ translatedContent: String,
        fallbackMetadata: [MetadataEntry]
    ) -> (metadata: [MetadataEntry], body: String) {
        let parsed = parse(translatedContent)
        if !parsed.metadata.isEmpty {
            return parsed
        }
        return (fallbackMetadata, parsed.body)
    }

    private static func parseFrontmatterEntries(_ frontMatterText: String) -> [MetadataEntry] {
        if let dictionary = (try? Yams.load(yaml: frontMatterText)) as? [String: Any] {
            return dictionary.keys.sorted().compactMap { key in
                guard let value = dictionary[key] else { return nil }
                let renderedValue = stringifyMetadataValue(value)
                return MetadataEntry(id: "\(key):\(renderedValue)", key: key, value: renderedValue)
            }
        }
        return parseFrontmatterFallback(frontMatterText)
    }

    /// Resilient key:value parser for translated YAML frontmatter when an LLM leaves
    /// unquoted colons inside a translated scalar value (e.g. `description: 适用场景: ...`).
    private static func parseFrontmatterFallback(_ frontMatterText: String) -> [MetadataEntry] {
        var entriesByKey: [String: String] = [:]
        var currentKey: String?

        for rawLine in frontMatterText.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            let isIndented = rawLine.first == " " || rawLine.first == "\t"
            if isIndented, let key = currentKey {
                let existing = entriesByKey[key] ?? ""
                entriesByKey[key] = existing.isEmpty ? trimmed : "\(existing) \(trimmed)"
                continue
            }

            if let colonIndex = rawLine.firstIndex(of: ":") {
                let key = String(rawLine[..<colonIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
                let afterColon = rawLine.index(after: colonIndex)
                var value = String(rawLine[afterColon...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if value == "|" || value == ">" || value == "|-" || value == ">-" {
                    value = ""
                } else {
                    value = stripSurroundingYAMLQuotes(value)
                }
                if !key.isEmpty {
                    entriesByKey[key] = value
                    currentKey = key
                }
            }
        }

        return entriesByKey.keys.sorted().compactMap { key in
            guard let value = entriesByKey[key], !value.isEmpty else { return nil }
            return MetadataEntry(id: "\(key):\(value)", key: key, value: value)
        }
    }

    private static func stripSurroundingYAMLQuotes(_ raw: String) -> String {
        guard raw.count >= 2 else { return raw }
        if raw.hasPrefix("\""), raw.hasSuffix("\"") {
            let inner = String(raw.dropFirst().dropLast())
            var output = ""
            output.reserveCapacity(inner.count)
            var index = inner.startIndex
            while index < inner.endIndex {
                let ch = inner[index]
                let nextIndex = inner.index(after: index)
                if ch == "\\", nextIndex < inner.endIndex {
                    let escaped = inner[nextIndex]
                    switch escaped {
                    case "n":
                        output.append("\n")
                    case "\"":
                        output.append("\"")
                    case "\\":
                        output.append("\\")
                    default:
                        output.append(ch)
                        output.append(escaped)
                    }
                    index = inner.index(after: nextIndex)
                } else {
                    output.append(ch)
                    index = nextIndex
                }
            }
            return output
        }
        if raw.hasPrefix("'"), raw.hasSuffix("'") {
            let inner = String(raw.dropFirst().dropLast())
            return inner.replacingOccurrences(of: "''", with: "'")
        }
        return raw
    }

    private static func yamlScalar(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }

    private static func stringifyMetadataValue(_ value: Any) -> String {
        switch value {
        case let string as String:
            return string
        case let number as NSNumber:
            return number.stringValue
        case let values as [Any]:
            return values.map(stringifyMetadataValue).joined(separator: ", ")
        case let dictionary as [String: Any]:
            return dictionary.keys.sorted()
                .map { "\($0): \(stringifyMetadataValue(dictionary[$0] as Any))" }
                .joined(separator: ", ")
        default:
            return String(describing: value)
        }
    }
}
