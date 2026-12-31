import Foundation
import Observation

enum CacheGroup: String, CaseIterable, Sendable {
    case metadata, work, results
}

struct CacheEntry: Decodable, Sendable {
    enum Disposition: String, Decodable {
        case eligible, review, protected
    }

    let path: String
    let bytes: Int64
    let group: String
    let disposition: Disposition
    let reason: String
    let modifiedAt: String?
    let pid: Int?
    private let remote: String?
    let commit: String?
    let changes: String?

    var remoteLabel: String? {
        guard let remote, let url = URLComponents(string: remote),
              let scheme = url.scheme, ["https", "ssh", "git", "http"].contains(scheme.lowercased()),
              let host = url.host, !host.isEmpty else { return nil }
        return host + url.percentEncodedPath
    }
}

struct CachePlan: Decodable, Sendable {
    let entries: [CacheEntry]
    let digest: String
    let complete: Bool
    let eligibleBytes: Int64

    var canConfirm: Bool { complete && !digest.isEmpty }

    var legacy: [CacheEntry] {
        entries.filter { $0.disposition == .review && $0.group == "legacy" }
    }

    func eligible(in group: CacheGroup) -> [CacheEntry] {
        entries.filter { $0.disposition == .eligible && $0.group == group.rawValue }
    }
}

struct CacheReceipt: Decodable, Sendable {
    let removed: Int
    let removedBytes: Int64
    let skipped: Int
    let failed: Int
}

protocol DesktopCacheManaging: Sendable {
    func previewCache() async throws -> CachePlan
    func clearCache(digest: String, groups: [CacheGroup]) async throws -> CacheReceipt
}

@MainActor
@Observable
final class DesktopCacheMaintenance {
    enum Phase {
        case idle, checking, suggested(count: Int, bytes: Int64)
        case loading, preview(CachePlan), clearing, failed(Failure)
    }

    enum Failure {
        case changed, recoveryRequired, other(String)

        init(_ error: Error) {
            if case let BridgeClientError.commandFailed(_, response) = error {
                switch response?.errors.first?.code {
                case "PLAN_CHANGED": self = .changed; return
                case "RECOVERY_REQUIRED": self = .recoveryRequired; return
                default: break
                }
            }
            self = .other(error.localizedDescription)
        }
    }

    private let client: any DesktopCacheManaging
    private let memory: DesktopWorkspaceMemoryStore
    private(set) var phase = Phase.idle
    private(set) var receipt: CacheReceipt?
    var isPresented = false
    var selectedGroups: Set<CacheGroup> = []
    var selectedLegacyPaths: Set<String> = []

    init(client: any DesktopCacheManaging, memory: DesktopWorkspaceMemoryStore) {
        self.client = client
        self.memory = memory
    }

    func checkAfterBootstrap() async {
        guard case .idle = phase, !isPresented else { return }
        phase = .checking
        let summary = await Task.detached(priority: .utility) { [client, memory] () -> (Int, Int64)? in
            guard memory.cacheReviewDisposition == nil,
                  let plan = try? await client.previewCache(), plan.canConfirm else { return nil }
            let legacy = plan.legacy
            if legacy.isEmpty {
                await memory.recordCacheReview(.notNeeded)
                return nil
            }
            return (legacy.count, legacy.reduce(0) { $0 + $1.bytes })
        }.value
        guard case .checking = phase else { return }
        phase = summary.map { .suggested(count: $0.0, bytes: $0.1) } ?? .idle
    }

    func suggestionAppeared() async {
        await memory.recordCacheReview(.dismissed)
    }

    func load(selectEligible: Bool = false) async {
        phase = .loading
        selectedGroups.removeAll()
        selectedLegacyPaths.removeAll()
        do {
            let plan = try await client.previewCache()
            guard !Task.isCancelled else { return }
            phase = .preview(plan)
            if plan.canConfirm {
                if selectEligible {
                    selectedGroups = Set(CacheGroup.allCases.filter { !plan.eligible(in: $0).isEmpty })
                }
                await memory.recordCacheReview(.completed)
            }
        } catch {
            phase = .failed(Failure(error))
        }
    }

    var groupsToClear: [CacheGroup] {
        guard case .preview(let plan) = phase, plan.canConfirm else { return [] }
        return CacheGroup.allCases.filter { selectedGroups.contains($0) && !plan.eligible(in: $0).isEmpty }
    }

    var legacyURLs: [URL] {
        guard case .preview(let plan) = phase else { return [] }
        return plan.legacy.compactMap { entry in
            guard selectedLegacyPaths.contains(entry.path), entry.path.hasPrefix("/") else { return nil }
            return URL(fileURLWithPath: entry.path)
        }
    }

    func clearSelected() async {
        let groups = groupsToClear
        guard case .preview(let plan) = phase, !groups.isEmpty else { return }
        phase = .clearing
        receipt = nil
        do {
            receipt = try await client.clearCache(digest: plan.digest, groups: groups)
            await load()
        } catch {
            phase = .failed(Failure(error))
        }
    }

    func reset() {
        phase = .idle
        receipt = nil
    }
}
