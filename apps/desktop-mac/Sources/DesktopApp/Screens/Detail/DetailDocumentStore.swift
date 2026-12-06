import CryptoKit
import Foundation

@MainActor
final class DetailDocumentStore {
    struct LoadedDocument: Equatable, Sendable {
        let id: String
        let metadata: [MetadataEntry]
        let content: String
        let renderCacheKey: String
        let contentHash: String
    }

    private struct InFlightLoad {
        let token: UUID
        let task: Task<LoadedDocument, Error>
        var waiterCount: Int
    }

    typealias FileReader = @Sendable (String) throws -> String

    private var cache: [String: LoadedDocument] = [:]
    private var inFlight: [String: InFlightLoad] = [:]
    private var loadCountsByPath: [String: Int] = [:]
    private let fileReader: FileReader

    init(fileReader: @escaping FileReader = DetailDocumentStore.defaultFileReader) {
        self.fileReader = fileReader
    }

    func document(for descriptor: DocumentDescriptor) async throws -> LoadedDocument {
        if let cached = cache[descriptor.renderCacheKey] {
            return cached
        }
        let task: Task<LoadedDocument, Error>
        let token: UUID
        if let existing = inFlight[descriptor.renderCacheKey], existing.task.isCancelled {
            inFlight[descriptor.renderCacheKey] = nil
        }
        if var existing = inFlight[descriptor.renderCacheKey] {
            existing.waiterCount += 1
            inFlight[descriptor.renderCacheKey] = existing
            task = existing.task
            token = existing.token
        } else {
            let createdTask = Task(priority: .userInitiated) { [fileReader, descriptor] in
                try await Self.loadDocument(fileReader: fileReader, descriptor: descriptor)
            }
            let entry = InFlightLoad(token: UUID(), task: createdTask, waiterCount: 1)
            inFlight[descriptor.renderCacheKey] = entry
            loadCountsByPath[descriptor.path, default: 0] += 1
            task = createdTask
            token = entry.token
        }

        return try await withTaskCancellationHandler {
            do {
                let loaded = try await task.value
                try Task.checkCancellation()
                finishLoadIfCurrent(loaded, for: descriptor.renderCacheKey, token: token)
                return loaded
            } catch {
                clearInFlightIfCurrent(for: descriptor.renderCacheKey, token: token)
                throw error
            }
        } onCancel: {
            Task { @MainActor [self] in
                cancelWaiter(for: descriptor.renderCacheKey, token: token)
            }
        }
    }

    func debugLoadCount(for path: String) -> Int {
        loadCountsByPath[path, default: 0]
    }

    func readRawDocument(at path: String) throws -> (content: String, contentHash: String) {
        let content = try fileReader(path)
        let hash = SHA256.hash(data: Data(content.utf8))
            .compactMap { String(format: "%02x", $0) }
            .joined()
        return (content, hash)
    }

    func invalidate(renderCacheKey: String) {
        cache.removeValue(forKey: renderCacheKey)
    }

    nonisolated private static func defaultFileReader(path: String) throws -> String {
        try String(contentsOfFile: path, encoding: .utf8)
    }

    private func finishLoadIfCurrent(_ loaded: LoadedDocument, for renderCacheKey: String, token: UUID) {
        guard let entry = inFlight[renderCacheKey], entry.token == token else {
            return
        }
        cache[renderCacheKey] = loaded
        inFlight[renderCacheKey] = nil
    }

    private func clearInFlightIfCurrent(for renderCacheKey: String, token: UUID) {
        guard let entry = inFlight[renderCacheKey], entry.token == token else {
            return
        }
        inFlight[renderCacheKey] = nil
    }

    private func cancelWaiter(for renderCacheKey: String, token: UUID) {
        guard var entry = inFlight[renderCacheKey], entry.token == token else {
            return
        }
        entry.waiterCount -= 1
        if entry.waiterCount <= 0 {
            entry.task.cancel()
            inFlight[renderCacheKey] = nil
            return
        }
        inFlight[renderCacheKey] = entry
    }

    nonisolated private static func loadDocument(
        fileReader: @escaping FileReader,
        descriptor: DocumentDescriptor
    ) async throws -> LoadedDocument {
        try await withThrowingTaskGroup(of: LoadedDocument.self) { group in
            group.addTask(priority: .userInitiated) {
                try Task.checkCancellation()
                let raw = try readRawDocument(fileReader: fileReader, descriptor: descriptor)
                try Task.checkCancellation()
                if Self.isYAMLDocumentPath(descriptor.path) {
                    return LoadedDocument(
                        id: descriptor.id,
                        metadata: [],
                        content: Self.yamlFencedContent(raw),
                        renderCacheKey: descriptor.renderCacheKey,
                        contentHash: Self.hash(raw)
                    )
                }
                let parsed = DetailDocumentParser.parse(raw)
                try Task.checkCancellation()
                return LoadedDocument(
                    id: descriptor.id,
                    metadata: parsed.metadata,
                    content: parsed.body,
                    renderCacheKey: descriptor.renderCacheKey,
                    contentHash: Self.hash(raw)
                )
            }

            let loaded = try await group.next() ?? {
                throw CancellationError()
            }()
            group.cancelAll()
            return loaded
        }
    }

    nonisolated private static func hash(_ content: String) -> String {
        SHA256.hash(data: Data(content.utf8)).compactMap { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func isYAMLDocumentPath(_ path: String) -> Bool {
        let lowercased = path.lowercased()
        return lowercased.hasSuffix(".yaml") || lowercased.hasSuffix(".yml")
    }

    nonisolated private static func yamlFencedContent(_ raw: String) -> String {
        var longestBacktickRun = 0
        var currentBacktickRun = 0
        for character in raw {
            if character == "`" {
                currentBacktickRun += 1
                longestBacktickRun = max(longestBacktickRun, currentBacktickRun)
            } else {
                currentBacktickRun = 0
            }
        }
        let fence = String(repeating: "`", count: max(3, longestBacktickRun + 1))
        let body = raw.trimmingCharacters(in: .newlines)
        return "\(fence)yaml\n\(body)\n\(fence)"
    }

    nonisolated private static func readRawDocument(
        fileReader: @escaping FileReader,
        descriptor: DocumentDescriptor
    ) throws -> String {
        do {
            return try fileReader(descriptor.path)
        } catch {
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain, nsError.code == NSFileReadNoSuchFileError {
                let title = descriptor.title
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return title == "SKILL.md"
                    ? Self.localizedWarmup("detail.document.skill_unavailable")
                    : Self.localizedWarmup(
                        "detail.document.unavailable",
                        title.isEmpty ? Self.localizedWarmup("detail.document.default_title") : title
                    )
            }
            throw error
        }
    }

    nonisolated private static func localizedWarmup(_ key: String, _ arguments: String...) -> String {
        let rawValue = UserDefaults.standard.string(forKey: DesktopLanguage.storageKey)
        if rawValue == nil, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return PresentationText.localized(key, arguments).resolve(locale: DesktopLanguage.en.locale)
        }
        return PresentationText.localized(key, arguments)
            .resolve(locale: DesktopLanguage(storageValue: rawValue ?? DesktopLanguage.system.rawValue).locale)
    }
}
