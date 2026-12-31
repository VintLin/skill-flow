import XCTest
@testable import SkillFlowDesktop

@MainActor
final class DesktopCacheMaintenanceTests: XCTestCase {
    private func memory(root: URL? = nil) -> DesktopWorkspaceMemoryStore {
        let directory = root ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        if root == nil { addTeardownBlock { try? FileManager.default.removeItem(at: directory) } }
        let store = DesktopWorkspaceMemoryStore(
            stateRootURL: directory,
            suiteUserDefaults: UserDefaults(suiteName: UUID().uuidString)!,
            legacyDomainNames: []
        )
        store.ensureMigratedFromLegacyDomains()
        return store
    }

    private func plan(_ entries: String, complete: Bool = true) throws -> CachePlan {
        let json = """
        {"digest":"review-1","eligibleBytes":4,"complete":\(complete),"entries":[\(entries)]}
        """
        return try JSONDecoder().decode(CachePlan.self, from: Data(json.utf8))
    }

    private let legacy = """
        {"path":"/a","group":"legacy","disposition":"review","reason":"LEGACY_CHECK","bytes":45,
         "remote":"https://me:secret@example.org/team/repo?token=secret#ref","pid":1234567},
        {"path":"/b","group":"legacy","disposition":"review","reason":"LEGACY_CHECK","bytes":67,
         "remote":"file:///Users/private/repo"}
        """
    private let other = """
        {"path":"/metadata","group":"metadata","disposition":"eligible","reason":"METADATA","bytes":2},
        {"path":"/work","group":"work","disposition":"eligible","reason":"EXPIRED_WORK","bytes":2},
        {"path":"/protected","group":"legacy","disposition":"protected","reason":"OWNER_ACTIVE","bytes":10},
        {"path":"/results","group":"results","disposition":"protected","reason":"CURRENT_RESULT","bytes":5}
        """

    func testReviewSelectionsNeverSendLegacyOrProtectedEntriesAndClearRefreshes() async throws {
        let client = CacheClientStub([try plan(legacy + "," + other), try plan(legacy)])
        let store = memory()
        let cache = DesktopCacheMaintenance(client: client, memory: store)
        await cache.load(selectEligible: true)
        XCTAssertEqual(cache.groupsToClear, [.metadata, .work])
        XCTAssertTrue(cache.legacyURLs.isEmpty)
        guard case .preview(let preview) = cache.phase else { return XCTFail("Missing preview") }
        XCTAssertEqual(preview.legacy.map(\.remoteLabel), ["example.org/team/repo", nil])
        XCTAssertEqual(store.cacheReviewDisposition, .completed)

        cache.selectedGroups = [.results]
        cache.selectedLegacyPaths = ["/a", "/b", "/protected", "/metadata", "/unknown"]
        XCTAssertEqual(cache.legacyURLs.map(\.path), ["/a", "/b"])
        await cache.clearSelected()
        cache.selectedGroups.insert(.work)
        await cache.clearSelected()
        let requests = await client.clears
        XCTAssertEqual(requests.map(\.digest), ["review-1"])
        XCTAssertEqual(requests.map(\.groups), [[.work]])
        XCTAssertEqual(cache.receipt?.removedBytes, 2)
        XCTAssertTrue(cache.groupsToClear.isEmpty)
        XCTAssertTrue(cache.legacyURLs.isEmpty)
        guard case .preview(let refreshed) = cache.phase else { return XCTFail("Missing refreshed preview") }
        XCTAssertEqual(refreshed.entries.map(\.path), ["/a", "/b"])
    }

    func testOnlyDisplayedSuggestionIsConsumedAndPersistsPerStateRoot() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let client = CacheClientStub([try plan(legacy), try plan(legacy), try plan(legacy)])
        let store = memory(root: root)
        let cache = DesktopCacheMaintenance(client: client, memory: store)
        async let first: Void = cache.checkAfterBootstrap()
        async let second: Void = cache.checkAfterBootstrap()
        _ = await (first, second)
        guard case .suggested(count: 2, bytes: 112) = cache.phase else { return XCTFail("Expected one suggestion") }
        XCTAssertNil(store.cacheReviewDisposition)
        XCTAssertFalse(cache.isPresented)
        await cache.suggestionAppeared()
        let reloaded = memory(root: root)
        XCTAssertEqual(reloaded.cacheReviewDisposition, .dismissed)
        let nextLaunch = DesktopCacheMaintenance(client: client, memory: reloaded)
        await nextLaunch.checkAfterBootstrap()
        guard case .idle = nextLaunch.phase else { return XCTFail("The suggestion repeated") }
        let scans = await client.scans
        XCTAssertEqual(scans, 1)

        await nextLaunch.load()
        XCTAssertEqual(store.cacheReviewDisposition, .completed)
        let anotherRoot = DesktopCacheMaintenance(client: client, memory: memory())
        await anotherRoot.checkAfterBootstrap()
        guard case .suggested = anotherRoot.phase else { return XCTFail("Other root was suppressed") }
    }

    func testEmptyEligibleAndProtectedOnlyScansDoNotPrompt() async throws {
        for entries in ["", other] {
            let store = memory()
            let client = CacheClientStub([try plan(entries)])
            let cache = DesktopCacheMaintenance(client: client, memory: store)
            await cache.checkAfterBootstrap()
            guard case .idle = cache.phase else { return XCTFail("Unexpected suggestion") }
            XCTAssertEqual(store.cacheReviewDisposition, .notNeeded)
            await cache.checkAfterBootstrap()
            let scans = await client.scans
            XCTAssertEqual(scans, 1)
        }
    }

    func testFailedAndIncompleteScansRetryAndAnIncompletePreviewCannotClear() async throws {
        let incomplete = try plan(legacy + "," + other, complete: false)
        let client = CacheClientStub([nil, incomplete, try plan(legacy), incomplete])
        let store = memory()
        let cache = DesktopCacheMaintenance(client: client, memory: store)
        for _ in 0..<2 {
            await cache.checkAfterBootstrap()
            guard case .idle = cache.phase else { return XCTFail("Unexpected suggestion") }
            XCTAssertNil(store.cacheReviewDisposition)
        }
        await cache.checkAfterBootstrap()
        guard case .suggested = cache.phase else { return XCTFail("Missing suggestion on retry") }
        await cache.load(selectEligible: true)
        cache.selectedGroups = [.work]
        XCTAssertTrue(cache.groupsToClear.isEmpty)
        await cache.clearSelected()
        let clears = await client.clears
        XCTAssertTrue(clears.isEmpty)
        XCTAssertNil(store.cacheReviewDisposition)
    }
}

private actor CacheClientStub: DesktopCacheManaging {
    let responses: [CachePlan?]
    var clears: [(digest: String, groups: [CacheGroup])] = []
    var scans = 0

    init(_ responses: [CachePlan?]) { self.responses = responses }

    func previewCache() async throws -> CachePlan {
        defer { scans += 1 }
        guard scans < responses.count, let response = responses[scans] else { throw BridgeClientError.invalidResponse }
        return response
    }

    func clearCache(digest: String, groups: [CacheGroup]) async throws -> CacheReceipt {
        clears.append((digest, groups))
        return CacheReceipt(removed: 1, removedBytes: 2, skipped: 0, failed: 0)
    }
}
