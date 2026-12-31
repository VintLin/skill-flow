import Darwin
import Foundation

private final class DesktopWorkspaceFileCache: @unchecked Sendable {
    struct FileSignature: Equatable {
        let dev: Int32
        let inode: UInt64
        let fileSize: Int64
        let mtimeSec: Int
        let mtimeNsec: Int
        let ctimeSec: Int
        let ctimeNsec: Int

        init(stat st: stat) {
            self.dev = st.st_dev
            self.inode = st.st_ino
            self.fileSize = st.st_size
            self.mtimeSec = st.st_mtimespec.tv_sec
            self.mtimeNsec = st.st_mtimespec.tv_nsec
            self.ctimeSec = st.st_ctimespec.tv_sec
            self.ctimeNsec = st.st_ctimespec.tv_nsec
        }
    }

    struct Entry {
        let signature: FileSignature
        let file: DesktopWorkspaceFile
        let unknownTopLevelValues: [String: Any]
    }

    static let shared = DesktopWorkspaceFileCache()
    private static let maxCachedPaths = 64

    private let lock = NSLock()
    private var entriesByPath: [String: Entry] = [:]
    private var verifiedMigrationPaths: Set<String> = []

    static func fileSignature(atPath path: String) -> FileSignature? {
        var st = stat()
        guard stat(path, &st) == 0 else { return nil }
        return FileSignature(stat: st)
    }

    /// Reads the file via an open descriptor and binds the returned `FileSignature`
    /// to that exact inode via `fstat` before and after reading. If the file mutates
    /// in place during the read, retries once and returns `signature == nil` if still changing.
    static func readFileWithBoundSignature(atPath path: String) -> (data: Data, signature: FileSignature?)? {
        for attempt in 0..<2 {
            let fd = Darwin.open(path, O_RDONLY | O_CLOEXEC)
            guard fd >= 0 else { return nil }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var beforeStat = stat()
            guard fstat(fd, &beforeStat) == 0 else { return nil }
            guard let data = try? handle.readToEnd() ?? Data() else { return nil }
            var afterStat = stat()
            guard fstat(fd, &afterStat) == 0 else {
                return (data, nil)
            }
            let beforeSig = FileSignature(stat: beforeStat)
            let afterSig = FileSignature(stat: afterStat)
            if beforeSig == afterSig {
                return (data, beforeSig)
            }
            if attempt == 1 {
                return (data, nil)
            }
        }
        return nil
    }

    func cachedEntry(forPath path: String, signature: FileSignature) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entriesByPath[path], entry.signature == signature else {
            return nil
        }
        return entry
    }

    func store(_ entry: Entry, forPath path: String) {
        lock.lock()
        if entriesByPath.count >= Self.maxCachedPaths, entriesByPath[path] == nil {
            entriesByPath.removeAll(keepingCapacity: true)
            verifiedMigrationPaths.removeAll(keepingCapacity: true)
        }
        entriesByPath[path] = entry
        verifiedMigrationPaths.insert(path)
        lock.unlock()
    }

    func invalidate(forPath path: String) {
        lock.lock()
        entriesByPath.removeValue(forKey: path)
        verifiedMigrationPaths.remove(path)
        lock.unlock()
    }

    func isMigrationVerified(forPath path: String) -> Bool {
        lock.lock()
        let verified = verifiedMigrationPaths.contains(path)
        lock.unlock()
        guard verified else { return false }
        if Self.fileSignature(atPath: path) != nil {
            return true
        }
        invalidate(forPath: path)
        return false
    }

    func markMigrationVerified(forPath path: String) {
        lock.lock()
        verifiedMigrationPaths.insert(path)
        lock.unlock()
    }
}

private final class DesktopTagCollectionSnapshot: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: GroupTagCollection?
    var value: GroupTagCollection? {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }
}

private final class DesktopFileMigrationState: @unchecked Sendable {
    private let lock = NSLock()
    private var _blocked = false
    private var _verified = false
    var blocked: Bool {
        get { lock.withLock { _blocked } }
        set { lock.withLock { _blocked = newValue } }
    }
    var verified: Bool {
        get { lock.withLock { _verified } }
        set { lock.withLock { _verified = newValue } }
    }
}

private final class DesktopUnknownTopLevelSnapshot: @unchecked Sendable {
    private let lock = NSLock()
    private var _values: [String: Any] = [:]
    var values: [String: Any] {
        get { lock.withLock { _values } }
        set { lock.withLock { _values = newValue } }
    }
}

enum HomeLayoutMode: String, Codable, Sendable {
    case cards
    case listMatrix
}

enum HomeGroupingMode: String, Codable, Sendable, CaseIterable {
    case source
    case author
}

struct DesktopViewPreferences: Codable, Equatable, Sendable {
    var homeLayout: HomeLayoutMode
    var lastAgentViewId: String?
    var collapsedMatrixGroupIds: [String]
    var isHomeBulkSelectionMode: Bool
    var homeGroupingMode: HomeGroupingMode
    var collapsedAuthorKeys: [String]

    static let `default` = DesktopViewPreferences(
        homeLayout: .cards,
        lastAgentViewId: nil,
        collapsedMatrixGroupIds: [],
        isHomeBulkSelectionMode: false,
        homeGroupingMode: .source,
        collapsedAuthorKeys: []
    )

    init(
        homeLayout: HomeLayoutMode,
        lastAgentViewId: String?,
        collapsedMatrixGroupIds: [String],
        isHomeBulkSelectionMode: Bool,
        homeGroupingMode: HomeGroupingMode = .source,
        collapsedAuthorKeys: [String] = []
    ) {
        self.homeLayout = homeLayout
        self.lastAgentViewId = lastAgentViewId
        self.collapsedMatrixGroupIds = collapsedMatrixGroupIds
        self.isHomeBulkSelectionMode = isHomeBulkSelectionMode
        self.homeGroupingMode = homeGroupingMode
        self.collapsedAuthorKeys = collapsedAuthorKeys
    }

    private enum CodingKeys: String, CodingKey {
        case homeLayout
        case lastAgentViewId
        case collapsedMatrixGroupIds
        case isHomeBulkSelectionMode
        case homeGroupingMode
        case collapsedAuthorKeys
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        homeLayout = try container.decodeIfPresent(HomeLayoutMode.self, forKey: .homeLayout) ?? .cards
        lastAgentViewId = try container.decodeIfPresent(String.self, forKey: .lastAgentViewId)
        collapsedMatrixGroupIds = try container.decodeIfPresent([String].self, forKey: .collapsedMatrixGroupIds) ?? []
        isHomeBulkSelectionMode = try container.decodeIfPresent(Bool.self, forKey: .isHomeBulkSelectionMode) ?? false
        homeGroupingMode = try container.decodeIfPresent(HomeGroupingMode.self, forKey: .homeGroupingMode) ?? .source
        collapsedAuthorKeys = try container.decodeIfPresent([String].self, forKey: .collapsedAuthorKeys) ?? []
    }
}

private struct DesktopWorkspaceFile: Codable {
    static let currentSchemaVersion = 2
    var schemaVersion: Int = Self.currentSchemaVersion
    var migrationGeneration: String
    var agentDisplayVisibility: [String: Bool]
    var groupTags: GroupTagCollection
    var privateNotesByKey: [String: PrivateNote] = [:]
    var externalCandidateDispositions: [String: ExternalCandidateDisposition] = [:]
    var sharedRootPresentations: [String: SharedRootPresentation] = [:]
    var viewPreferences: DesktopViewPreferences? = nil
    var cacheReviewV1: CacheReviewDisposition?
    private var unknownFields: [String: AnyCodable] = [:]

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case schemaVersion, migrationGeneration, agentDisplayVisibility, groupTags, privateNotesByKey
        case externalCandidateDispositions, sharedRootPresentations, viewPreferences, cacheReviewV1
    }

    init(
        schemaVersion: Int = Self.currentSchemaVersion,
        migrationGeneration: String,
        agentDisplayVisibility: [String: Bool],
        groupTags: GroupTagCollection,
        privateNotesByKey: [String: PrivateNote] = [:],
        externalCandidateDispositions: [String: ExternalCandidateDisposition] = [:],
        sharedRootPresentations: [String: SharedRootPresentation] = [:],
        viewPreferences: DesktopViewPreferences? = nil,
        unknownFields: [String: AnyCodable] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.migrationGeneration = migrationGeneration
        self.agentDisplayVisibility = agentDisplayVisibility
        self.groupTags = groupTags
        self.privateNotesByKey = privateNotesByKey
        self.externalCandidateDispositions = externalCandidateDispositions
        self.sharedRootPresentations = sharedRootPresentations
        self.viewPreferences = viewPreferences
        self.unknownFields = unknownFields
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        migrationGeneration = try container.decode(String.self, forKey: .migrationGeneration)
        agentDisplayVisibility = try container.decode([String: Bool].self, forKey: .agentDisplayVisibility)
        groupTags = try container.decode(GroupTagCollection.self, forKey: .groupTags)
        privateNotesByKey = try container.decodeIfPresent([String: PrivateNote].self, forKey: .privateNotesByKey) ?? [:]
        externalCandidateDispositions = try container.decodeIfPresent([String: ExternalCandidateDisposition].self, forKey: .externalCandidateDispositions) ?? [:]
        sharedRootPresentations = try container.decodeIfPresent([String: SharedRootPresentation].self, forKey: .sharedRootPresentations) ?? [:]
        viewPreferences = try container.decodeIfPresent(DesktopViewPreferences.self, forKey: .viewPreferences)
        cacheReviewV1 = try container.decodeIfPresent(CacheReviewDisposition.self, forKey: .cacheReviewV1)
        let all = try decoder.container(keyedBy: DynamicCodingKey.self)
        var unknown: [String: AnyCodable] = [:]
        for key in all.allKeys where CodingKeys(rawValue: key.stringValue) == nil {
            unknown[key.stringValue] = try all.decode(AnyCodable.self, forKey: key)
        }
        unknownFields = unknown
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: DynamicCodingKey.self)
        try container.encode(schemaVersion, forKey: DynamicCodingKey(CodingKeys.schemaVersion.rawValue))
        try container.encode(migrationGeneration, forKey: DynamicCodingKey(CodingKeys.migrationGeneration.rawValue))
        try container.encode(agentDisplayVisibility, forKey: DynamicCodingKey(CodingKeys.agentDisplayVisibility.rawValue))
        try container.encode(groupTags, forKey: DynamicCodingKey(CodingKeys.groupTags.rawValue))
        try container.encode(privateNotesByKey, forKey: DynamicCodingKey(CodingKeys.privateNotesByKey.rawValue))
        try container.encode(externalCandidateDispositions, forKey: DynamicCodingKey(CodingKeys.externalCandidateDispositions.rawValue))
        try container.encode(sharedRootPresentations, forKey: DynamicCodingKey(CodingKeys.sharedRootPresentations.rawValue))
        try container.encodeIfPresent(cacheReviewV1, forKey: DynamicCodingKey(CodingKeys.cacheReviewV1.rawValue))
        if let viewPreferences {
            try container.encode(viewPreferences, forKey: DynamicCodingKey(CodingKeys.viewPreferences.rawValue))
        }
        for (key, value) in unknownFields where CodingKeys(rawValue: key) == nil {
            try container.encode(value, forKey: DynamicCodingKey(key))
        }
    }
}

private struct DynamicCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int? = nil

    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.init(stringValue) }
    init?(intValue: Int) { return nil }
}

enum CacheReviewDisposition: String, Codable, Sendable {
    case completed, dismissed, notNeeded
}

struct ExternalCandidateDisposition: Codable, Equatable {
    let candidateId: String
    let realPath: String
    let contentHash: String
    let disposition: String
    let updatedAt: String
}

struct SharedRootPresentation: Codable, Equatable {
    let path: String
    let acknowledgedAt: String?
    let showInheritanceHint: Bool
}

struct PrivateNote: Codable, Equatable, Sendable {
    let text: String
    let updatedAt: String
    let source: String?

    init(text: String, updatedAt: String, source: String? = nil) {
        self.text = text
        self.updatedAt = updatedAt
        self.source = source
    }
}

/// Durable desktop-only organization state.
///
/// Production uses `~/.skillflow/desktop.json`; injected UserDefaults remain available
/// for isolated legacy tests. UserDefaults are read-only migration inputs in production.
struct DesktopWorkspaceMemoryStore: @unchecked Sendable {
    static let suiteName = "com.skillflow.desktop.shared"
    static let migrationCompletedKey = "desktop.workspaceMemory.migrationCompleted"

    static let agentDisplayPreferencesKey = "desktop.agentDisplayPreferences"
    static let tagCollectionKey = "desktop.groupTags.v2.tagsByGroupKey"
    static let legacyCustomTagsKey = GroupTagMigration.legacyCustomTagsKey

    private static let workspaceMemoryKeys = [
        agentDisplayPreferencesKey,
        tagCollectionKey,
        legacyCustomTagsKey,
    ]

    static let knownLegacyBundleDomains: [String] = [
        "com.skillflow.desktop.universal",
        "com.skillflow.desktop.arm64",
        "com.skillflow.desktop.x86_64",
        "com.skillflow.desktop.dev.universal",
        "com.skillflow.desktop.dev.arm64",
        "com.skillflow.desktop.dev.x86_64",
    ]

    let userDefaults: UserDefaults
    private let stateRootURL: URL?
    private let legacyDomainNames: [String]
    private let legacyDomainReader: (String) -> [String: Any]?
    private let tagCollectionSnapshot = DesktopTagCollectionSnapshot()
    private let fileMigrationState = DesktopFileMigrationState()
    private let unknownTopLevelSnapshot = DesktopUnknownTopLevelSnapshot()
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    nonisolated(unsafe) private static let sharedSuiteDefaults: UserDefaults = {
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            preconditionFailure("DesktopWorkspaceMemoryStore: failed to open shared suite \(suiteName)")
        }
        return defaults
    }()

    static func makeShared() -> DesktopWorkspaceMemoryStore {
        let store = DesktopWorkspaceMemoryStore(
            stateRootURL: defaultStateRootURL(),
            suiteUserDefaults: makeSharedSuiteUserDefaults()
        )
        store.ensureMigratedFromLegacyDomains()
        return store
    }

    static func makeSharedSuiteUserDefaults() -> UserDefaults {
        sharedSuiteDefaults
    }

    static func defaultLegacyDomainNames() -> [String] {
        var names = knownLegacyBundleDomains
        if let bundleId = Bundle.main.bundleIdentifier, !names.contains(bundleId) {
            names.append(bundleId)
        }
        return names
    }

    static func defaultStateRootURL() -> URL {
        if let rawRoot = ProcessInfo.processInfo.environment["SKILL_FLOW_STATE_ROOT"], !rawRoot.isEmpty {
            return URL(fileURLWithPath: rawRoot, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".skillflow", isDirectory: true)
    }

    init(
        userDefaults: UserDefaults,
        legacyDomainNames: [String] = DesktopWorkspaceMemoryStore.defaultLegacyDomainNames(),
        legacyDomainReader: @escaping (String) -> [String: Any]? = { UserDefaults.standard.persistentDomain(forName: $0) }
    ) {
        self.userDefaults = userDefaults
        self.stateRootURL = nil
        self.legacyDomainNames = legacyDomainNames
        self.legacyDomainReader = legacyDomainReader
    }

    init(
        stateRootURL: URL,
        suiteUserDefaults: UserDefaults,
        legacyDomainNames: [String] = DesktopWorkspaceMemoryStore.defaultLegacyDomainNames(),
        legacyDomainReader: @escaping (String) -> [String: Any]? = { UserDefaults.standard.persistentDomain(forName: $0) }
    ) {
        self.userDefaults = suiteUserDefaults
        self.stateRootURL = stateRootURL
        self.legacyDomainNames = legacyDomainNames
        self.legacyDomainReader = legacyDomainReader
    }

    func loadAgentDisplayPreferences() -> [AgentDisplayPreference] {
        ensureMigratedFromLegacyDomains()
        if stateRootURL != nil {
            guard let file = readDesktopFile() else { return [] }
            var preferences = AgentDisplayCatalog.defaultPreferences().map { preference in
                var preference = preference
                preference.isVisible = file.agentDisplayVisibility[preference.targetId] ?? true
                return preference
            }
            let knownTargetIds = Set(preferences.map(\.targetId))
            let unknownPreferences = file.agentDisplayVisibility.keys
                .filter { !knownTargetIds.contains($0) }
                .sorted()
                .enumerated()
                .map { index, targetId in
                    AgentDisplayPreference(
                        targetId: targetId,
                        isVisible: file.agentDisplayVisibility[targetId] ?? true,
                        sortOrder: preferences.count + index
                    )
                }
            preferences.append(contentsOf: unknownPreferences)
            return preferences
        }
        guard let data = userDefaults.data(forKey: Self.agentDisplayPreferencesKey) else { return [] }
        return (try? decoder.decode([AgentDisplayPreference].self, from: data)) ?? []
    }

    func saveAgentDisplayPreferences(_ preferences: [AgentDisplayPreference]) {
        ensureMigratedFromLegacyDomains()
        if stateRootURL != nil {
            updateDesktopFile { file in
                var next = file
                next.agentDisplayVisibility = Dictionary(preferences.map { ($0.targetId, $0.isVisible) }, uniquingKeysWith: { _, latest in latest })
                return next
            }
            return
        }
        userDefaults.set(try? encoder.encode(preferences), forKey: Self.agentDisplayPreferencesKey)
    }

    func loadTagCollection() -> GroupTagCollection {
        ensureMigratedFromLegacyDomains()
        if stateRootURL != nil {
            let collection = readDesktopFile()?.groupTags ?? GroupTagCollection()
            tagCollectionSnapshot.value = collection
            return collection
        }

        let collection: GroupTagCollection
        if let data = userDefaults.data(forKey: Self.tagCollectionKey),
           let decoded = try? decoder.decode(GroupTagCollection.self, from: data),
           decoded.schemaVersion <= GroupTagCollection.currentSchemaVersion {
            collection = decoded
        } else {
            collection = migrateLegacyStoredTagsIfNeeded() ?? GroupTagCollection()
        }
        tagCollectionSnapshot.value = collection
        return collection
    }

    func saveTagCollection(_ tagCollection: GroupTagCollection) {
        ensureMigratedFromLegacyDomains()
        if stateRootURL != nil {
            let written = updateDesktopFile { file in
                var next = file
                next.groupTags = mergeTagCollection(tagCollection, onto: file.groupTags, baseline: tagCollectionSnapshot.value)
                return next
            }
            tagCollectionSnapshot.value = written?.groupTags
            return
        }

        let latest = readTagCollectionFromSuite() ?? GroupTagCollection()
        let merged = mergeTagCollection(tagCollection, onto: latest, baseline: tagCollectionSnapshot.value)
        writeTagCollection(merged)
        tagCollectionSnapshot.value = merged
    }

    func privateNote(for key: String) -> PrivateNote? {
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return readDesktopFile()?.privateNotesByKey[key]
    }

    @discardableResult
    func savePrivateNote(_ text: String, for key: String, updatedAt: String = ISO8601DateFormatter().string(from: Date())) -> Bool {
        let normalizedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedKey.isEmpty, normalizedText.unicodeScalars.count <= 4_000 else { return false }
        if stateRootURL == nil { return false }
        return updateDesktopFile { file in
            var next = file
            if normalizedText.isEmpty {
                next.privateNotesByKey.removeValue(forKey: normalizedKey)
            } else {
                next.privateNotesByKey[normalizedKey] = PrivateNote(text: normalizedText, updatedAt: updatedAt, source: "user")
            }
            return next
        } != nil
    }

    var privateNotes: [String: PrivateNote] {
        readDesktopFile()?.privateNotesByKey ?? [:]
    }

    var cacheReviewDisposition: CacheReviewDisposition? {
        readDesktopFile()?.cacheReviewV1
    }

    func recordCacheReview(_ disposition: CacheReviewDisposition) async {
        func shouldRecord(_ previous: CacheReviewDisposition?) -> Bool {
            previous == nil || (previous == .dismissed && disposition == .completed)
        }
        guard shouldRecord(cacheReviewDisposition) else { return }
        _ = updateDesktopFile { current in
            var next = current
            if shouldRecord(current.cacheReviewV1) { next.cacheReviewV1 = disposition }
            return next
        }
    }

    var externalCandidateDispositions: [String: ExternalCandidateDisposition] {
        readDesktopFile()?.externalCandidateDispositions ?? [:]
    }

    var sharedRootPresentations: [String: SharedRootPresentation] {
        readDesktopFile()?.sharedRootPresentations ?? [:]
    }

    @discardableResult
    func saveExternalCandidateDisposition(_ disposition: ExternalCandidateDisposition) -> Bool {
        guard !disposition.candidateId.isEmpty, !disposition.realPath.isEmpty, !disposition.contentHash.isEmpty else { return false }
        return updateDesktopFile { file in
            var next = file
            next.externalCandidateDispositions[disposition.candidateId] = disposition
            return next
        } != nil
    }

    @discardableResult
    func saveSharedRootPresentation(_ presentation: SharedRootPresentation) -> Bool {
        guard !presentation.path.isEmpty else { return false }
        return updateDesktopFile { file in
            var next = file
            next.sharedRootPresentations[presentation.path] = presentation
            return next
        } != nil
    }

    func loadViewPreferences() -> DesktopViewPreferences {
        readDesktopFile()?.viewPreferences ?? .default
    }

    @discardableResult
    func updateViewPreferences(_ transform: (inout DesktopViewPreferences) -> Void) -> DesktopViewPreferences? {
        ensureMigratedFromLegacyDomains()
        return updateDesktopFile { file in
            var next = file
            var preferences = file.viewPreferences ?? .default
            transform(&preferences)
            next.viewPreferences = Self.normalizedViewPreferences(preferences)
            return next
        }?.viewPreferences
    }

    func saveViewPreferences(_ preferences: DesktopViewPreferences) {
        updateViewPreferences { current in
            current = preferences
        }
    }

    private static func normalizedViewPreferences(_ preferences: DesktopViewPreferences) -> DesktopViewPreferences {
        DesktopViewPreferences(
            homeLayout: preferences.homeLayout,
            lastAgentViewId: preferences.lastAgentViewId,
            collapsedMatrixGroupIds: Array(Set(preferences.collapsedMatrixGroupIds)).sorted(),
            // Selection mode is transient and must start inactive after relaunch.
            isHomeBulkSelectionMode: false,
            homeGroupingMode: preferences.homeGroupingMode,
            collapsedAuthorKeys: Array(Set(preferences.collapsedAuthorKeys.map { $0.lowercased() })).sorted()
        )
    }

    /// Creates `desktop.json` from read-only UserDefaults snapshots.
    /// A malformed new file is backed up and left in place, so this path cannot replace it with empty state.
    func ensureMigratedFromLegacyDomains() {
        guard let stateRootURL else {
            ensureSuiteMigratedFromLegacyDomains()
            return
        }
        guard !fileMigrationState.blocked, !fileMigrationState.verified else { return }
        let fileURL = desktopFileURL(for: stateRootURL)
        let path = fileURL.standardizedFileURL.path
        if DesktopWorkspaceFileCache.shared.isMigrationVerified(forPath: path) {
            fileMigrationState.verified = true
            return
        }
        guard !FileManager.default.fileExists(atPath: path) else {
            if readDesktopFile() == nil {
                fileMigrationState.blocked = true
            } else {
                fileMigrationState.verified = true
                DesktopWorkspaceFileCache.shared.markMigrationVerified(forPath: path)
            }
            return
        }
        writeDesktopFile(migrateLegacyCandidates(legacyCandidates()))
        fileMigrationState.verified = true
        DesktopWorkspaceFileCache.shared.markMigrationVerified(forPath: path)
    }

    func suiteHasWorkspaceMemoryData() -> Bool {
        Self.workspaceMemoryKeys.contains { userDefaults.data(forKey: $0) != nil }
    }

    private func readDesktopFile(bypassCache: Bool = false, isLockHeld: Bool = false) -> DesktopWorkspaceFile? {
        guard let stateRootURL else { return nil }
        guard !fileMigrationState.blocked else { return nil }
        let fileURL = desktopFileURL(for: stateRootURL)
        let path = fileURL.standardizedFileURL.path
        if !bypassCache,
           let signature = DesktopWorkspaceFileCache.fileSignature(atPath: path),
           let cached = DesktopWorkspaceFileCache.shared.cachedEntry(forPath: path, signature: signature) {
            unknownTopLevelSnapshot.values = cached.unknownTopLevelValues
            return cached.file
        }
        guard let readResult = DesktopWorkspaceFileCache.readFileWithBoundSignature(atPath: path) else {
            DesktopWorkspaceFileCache.shared.invalidate(forPath: path)
            if FileManager.default.fileExists(atPath: path) { backupInvalidDesktopFile(fileURL, stateRootURL: stateRootURL) }
            return nil
        }
        let data = readResult.data
        let boundSignature = readResult.signature
        if let file = try? decoder.decode(DesktopWorkspaceFile.self, from: data),
           file.schemaVersion == DesktopWorkspaceFile.currentSchemaVersion,
           file.migrationGeneration.hasPrefix("mg_"),
           file.groupTags.schemaVersion <= GroupTagCollection.currentSchemaVersion {
            captureUnknownTopLevelFields(from: data)
            if let boundSignature {
                DesktopWorkspaceFileCache.shared.store(
                    DesktopWorkspaceFileCache.Entry(
                        signature: boundSignature,
                        file: file,
                        unknownTopLevelValues: unknownTopLevelSnapshot.values
                    ),
                    forPath: path
                )
            }
            return file
        }
        if let legacy = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           (legacy["schemaVersion"] as? Int) == 1 {
            let migrateLocked: () throws -> DesktopWorkspaceFile? = {
                // Re-read under lock so a concurrent v2 writer is never overwritten by a stale v1 snapshot.
                guard let lockedRead = DesktopWorkspaceFileCache.readFileWithBoundSignature(atPath: path) else {
                    DesktopWorkspaceFileCache.shared.invalidate(forPath: path)
                    return nil
                }
                if let currentV2 = try? self.decoder.decode(DesktopWorkspaceFile.self, from: lockedRead.data),
                   currentV2.schemaVersion == DesktopWorkspaceFile.currentSchemaVersion,
                   currentV2.migrationGeneration.hasPrefix("mg_"),
                   currentV2.groupTags.schemaVersion <= GroupTagCollection.currentSchemaVersion {
                    self.captureUnknownTopLevelFields(from: lockedRead.data)
                    if let lockedSig = lockedRead.signature {
                        DesktopWorkspaceFileCache.shared.store(
                            DesktopWorkspaceFileCache.Entry(
                                signature: lockedSig,
                                file: currentV2,
                                unknownTopLevelValues: self.unknownTopLevelSnapshot.values
                            ),
                            forPath: path
                        )
                    }
                    return currentV2
                }
                guard var lockedLegacy = (try? JSONSerialization.jsonObject(with: lockedRead.data)) as? [String: Any],
                      (lockedLegacy["schemaVersion"] as? Int) == 1 else {
                    DesktopWorkspaceFileCache.shared.invalidate(forPath: path)
                    return nil
                }
                lockedLegacy["schemaVersion"] = DesktopWorkspaceFile.currentSchemaVersion
                if lockedLegacy["privateNotesByKey"] == nil {
                    lockedLegacy["privateNotesByKey"] = [String: Any]()
                }
                guard let migratedData = try? JSONSerialization.data(withJSONObject: lockedLegacy),
                      let migrated = try? self.decoder.decode(DesktopWorkspaceFile.self, from: migratedData),
                      migrated.migrationGeneration.hasPrefix("mg_") else {
                    DesktopWorkspaceFileCache.shared.invalidate(forPath: path)
                    return nil
                }
                self.captureUnknownTopLevelFields(from: migratedData)
                try migratedData.write(to: fileURL, options: .atomic)
                if let writtenSignature = DesktopWorkspaceFileCache.fileSignature(atPath: path) {
                    DesktopWorkspaceFileCache.shared.store(
                        DesktopWorkspaceFileCache.Entry(
                            signature: writtenSignature,
                            file: migrated,
                            unknownTopLevelValues: self.unknownTopLevelSnapshot.values
                        ),
                        forPath: path
                    )
                } else {
                    DesktopWorkspaceFileCache.shared.invalidate(forPath: path)
                }
                return migrated
            }
            do {
                if let result = isLockHeld
                    ? try migrateLocked()
                    : try withDesktopFileLock(stateRootURL: stateRootURL, migrateLocked) {
                    return result
                }
            } catch {
                DesktopWorkspaceFileCache.shared.invalidate(forPath: path)
            }
            return nil
        }
        DesktopWorkspaceFileCache.shared.invalidate(forPath: path)
        if FileManager.default.fileExists(atPath: path) { backupInvalidDesktopFile(fileURL, stateRootURL: stateRootURL) }
        return nil
    }

    private func writeDesktopFile(_ file: DesktopWorkspaceFile) {
        guard let stateRootURL, !fileMigrationState.blocked else { return }
        let fileURL = desktopFileURL(for: stateRootURL)
        let path = fileURL.standardizedFileURL.path
        do {
            try FileManager.default.createDirectory(at: stateRootURL, withIntermediateDirectories: true)
            try withDesktopFileLock(stateRootURL: stateRootURL) {
                try encodeDesktopFilePreservingUnknownFields(file).write(to: fileURL, options: .atomic)
                if let signature = DesktopWorkspaceFileCache.fileSignature(atPath: path) {
                    DesktopWorkspaceFileCache.shared.store(
                        DesktopWorkspaceFileCache.Entry(
                            signature: signature,
                            file: file,
                            unknownTopLevelValues: unknownTopLevelSnapshot.values
                        ),
                        forPath: path
                    )
                } else {
                    DesktopWorkspaceFileCache.shared.invalidate(forPath: path)
                }
            }
        } catch {
            DesktopWorkspaceFileCache.shared.invalidate(forPath: path)
            assertionFailure("DesktopWorkspaceMemoryStore failed to write desktop.json: \(error)")
        }
    }

    @discardableResult
    private func updateDesktopFile(_ update: (DesktopWorkspaceFile) -> DesktopWorkspaceFile) -> DesktopWorkspaceFile? {
        guard let stateRootURL, !fileMigrationState.blocked else { return nil }
        let fileURL = desktopFileURL(for: stateRootURL)
        let path = fileURL.standardizedFileURL.path
        do {
            return try withDesktopFileLock(stateRootURL: stateRootURL) {
                guard let current = readDesktopFile(bypassCache: true, isLockHeld: true) else { return nil }
                let updated = update(current)
                try encodeDesktopFilePreservingUnknownFields(updated).write(to: fileURL, options: .atomic)
                if let signature = DesktopWorkspaceFileCache.fileSignature(atPath: path) {
                    DesktopWorkspaceFileCache.shared.store(
                        DesktopWorkspaceFileCache.Entry(
                            signature: signature,
                            file: updated,
                            unknownTopLevelValues: unknownTopLevelSnapshot.values
                        ),
                        forPath: path
                    )
                } else {
                    DesktopWorkspaceFileCache.shared.invalidate(forPath: path)
                }
                return updated
            }
        } catch {
            DesktopWorkspaceFileCache.shared.invalidate(forPath: path)
            assertionFailure("DesktopWorkspaceMemoryStore failed to update desktop.json: \(error)")
            return nil
        }
    }

    private func backupInvalidDesktopFile(_ fileURL: URL, stateRootURL: URL) {
        let backup = stateRootURL.appendingPathComponent(
            "desktop.json.invalid-\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString).bak"
        )
        try? FileManager.default.copyItem(at: fileURL, to: backup)
    }

    private func desktopFileURL(for stateRootURL: URL) -> URL {
        stateRootURL.appendingPathComponent("desktop.json", isDirectory: false)
    }

    private func captureUnknownTopLevelFields(from data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let known = Set(["schemaVersion", "migrationGeneration", "agentDisplayVisibility", "groupTags", "privateNotesByKey", "externalCandidateDispositions", "sharedRootPresentations", "viewPreferences", "cacheReviewV1"])
        unknownTopLevelSnapshot.values = object.filter { !known.contains($0.key) }
    }

    private func encodeDesktopFilePreservingUnknownFields(_ file: DesktopWorkspaceFile) throws -> Data {
        let encoded = try encoder.encode(file)
        guard var object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
            return encoded
        }
        for (key, value) in unknownTopLevelSnapshot.values where object[key] == nil {
            object[key] = value
        }
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    private func withDesktopFileLock<T>(stateRootURL: URL, _ body: () throws -> T) throws -> T {
        let fileManager = FileManager.default
        let lockURL = stateRootURL.appendingPathComponent(".desktop-workspace.lock", isDirectory: true)
        let deadline = Date().addingTimeInterval(120)
        while true {
            do {
                try fileManager.createDirectory(at: lockURL, withIntermediateDirectories: false)
                defer { try? fileManager.removeItem(at: lockURL) }
                return try body()
            } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileWriteFileExistsError {
                guard Date() < deadline else { throw error }
                usleep(25_000)
            }
        }
    }

    private func legacyCandidates() -> [LegacyWorkspaceCandidate] {
        var candidates: [LegacyWorkspaceCandidate] = []
        if let candidate = LegacyWorkspaceCandidate(priority: 300, values: workspaceValues(from: userDefaults)) {
            candidates.append(candidate)
        }
        for domainName in legacyDomainNames {
            guard let values = legacyDomainReader(domainName),
                  let candidate = LegacyWorkspaceCandidate(
                    priority: domainName.contains(".dev.") ? 100 : 200,
                    values: values
                  ) else { continue }
            candidates.append(candidate)
        }
        return candidates.sorted { $0.priority > $1.priority }
    }

    private func workspaceValues(from defaults: UserDefaults) -> [String: Any] {
        var values: [String: Any] = [:]
        for key in Self.workspaceMemoryKeys {
            if let data = defaults.data(forKey: key) { values[key] = data }
        }
        return values
    }

    private func migrateLegacyCandidates(_ candidates: [LegacyWorkspaceCandidate]) -> DesktopWorkspaceFile {
        var visibility: [String: Bool] = [:]
        var tagsByGroupKey: [String: [GroupTagPreference]] = [:]
        var orderedTagKeys: [String] = []
        var orderingMode: TagOrderingMode = .defaultCount

        for candidate in candidates {
            for preference in candidate.agentDisplayPreferences where visibility[preference.targetId] == nil {
                visibility[preference.targetId] = preference.isVisible
            }
            guard let collection = candidate.groupTags else { continue }
            for (key, tags) in collection.tagsByGroupKey where !tags.isEmpty && tagsByGroupKey[key] == nil {
                tagsByGroupKey[key] = tags
            }
            if orderedTagKeys.isEmpty && !collection.orderedTagKeys.isEmpty { orderedTagKeys = collection.orderedTagKeys }
            if orderingMode == .defaultCount && collection.orderingMode != .defaultCount { orderingMode = collection.orderingMode }
        }

        return DesktopWorkspaceFile(
            migrationGeneration: "mg_\(UUID().uuidString)",
            agentDisplayVisibility: visibility,
            groupTags: GroupTagCollection(
                schemaVersion: GroupTagCollection.currentSchemaVersion,
                tagsByGroupKey: tagsByGroupKey,
                orderedTagKeys: orderedTagKeys,
                orderingMode: orderingMode
            ),
            privateNotesByKey: [:]
        )
    }

    private func ensureSuiteMigratedFromLegacyDomains() {
        if userDefaults.bool(forKey: Self.migrationCompletedKey) { return }
        for candidate in legacyCandidates() { copyMissingWorkspaceKeys(from: candidate.values) }
        userDefaults.set(true, forKey: Self.migrationCompletedKey)
    }

    private func migrateLegacyStoredTagsIfNeeded() -> GroupTagCollection? {
        let collection = GroupTagMigration.migrateLegacyStoredTags(
            legacyData: userDefaults.data(forKey: Self.legacyCustomTagsKey),
            decoder: decoder
        )
        if let collection { writeTagCollection(collection) }
        return collection
    }

    private func writeTagCollection(_ tagCollection: GroupTagCollection) {
        userDefaults.set(try? encoder.encode(tagCollection), forKey: Self.tagCollectionKey)
    }

    private func readTagCollectionFromSuite() -> GroupTagCollection? {
        guard let data = userDefaults.data(forKey: Self.tagCollectionKey),
              let decoded = try? decoder.decode(GroupTagCollection.self, from: data),
              decoded.schemaVersion <= GroupTagCollection.currentSchemaVersion else { return nil }
        return decoded
    }

    private func mergeTagCollection(
        _ incoming: GroupTagCollection,
        onto latest: GroupTagCollection,
        baseline: GroupTagCollection?
    ) -> GroupTagCollection {
        guard let baseline else { return incoming }
        var merged = latest
        let groupKeys = Set(baseline.tagsByGroupKey.keys).union(incoming.tagsByGroupKey.keys)
        for key in groupKeys where baseline.tagsByGroupKey[key] != incoming.tagsByGroupKey[key] {
            if let tags = incoming.tagsByGroupKey[key] { merged.tagsByGroupKey[key] = tags }
            else { merged.tagsByGroupKey.removeValue(forKey: key) }
        }
        if baseline.schemaVersion != incoming.schemaVersion { merged.schemaVersion = incoming.schemaVersion }
        if baseline.orderedTagKeys != incoming.orderedTagKeys { merged.orderedTagKeys = incoming.orderedTagKeys }
        if baseline.orderingMode != incoming.orderingMode { merged.orderingMode = incoming.orderingMode }
        return merged
    }

    private func copyMissingWorkspaceKeys(from values: [String: Any]) {
        for key in Self.workspaceMemoryKeys {
            guard userDefaults.data(forKey: key) == nil, let data = values[key] as? Data else { continue }
            userDefaults.set(data, forKey: key)
        }
    }
}

private struct LegacyWorkspaceCandidate {
    let priority: Int
    let values: [String: Any]
    let agentDisplayPreferences: [AgentDisplayPreference]
    let groupTags: GroupTagCollection?

    init?(priority: Int, values: [String: Any]) {
        self.priority = priority
        self.values = values
        let decoder = JSONDecoder()
        let agentData = values[DesktopWorkspaceMemoryStore.agentDisplayPreferencesKey] as? Data
        self.agentDisplayPreferences = agentData.flatMap { try? decoder.decode([AgentDisplayPreference].self, from: $0) } ?? []

        if let tagData = values[DesktopWorkspaceMemoryStore.tagCollectionKey] as? Data,
           let collection = try? decoder.decode(GroupTagCollection.self, from: tagData),
           collection.schemaVersion <= GroupTagCollection.currentSchemaVersion {
            self.groupTags = collection
        } else {
            self.groupTags = GroupTagMigration.migrateLegacyStoredTags(
                legacyData: values[DesktopWorkspaceMemoryStore.legacyCustomTagsKey] as? Data,
                decoder: decoder
            )
        }

        guard !agentDisplayPreferences.isEmpty || groupTags != nil else { return nil }
    }
}
