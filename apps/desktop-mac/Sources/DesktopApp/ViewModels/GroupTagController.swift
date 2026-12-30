import Foundation

struct GroupTagDisplayItem: Identifiable, Equatable {
    let id: String
    let title: String
    let accent: DesktopAccentColor
}

struct GroupTagInputRule: Equatable {
    let maximumCharacters: Int
    let maximumWords: Int?

    static func forLocale(_ locale: Locale) -> GroupTagInputRule {
        switch DesktopLanguage.supportedIdentifier(for: locale.identifier) {
        case DesktopLanguage.zhHans.rawValue:
            return GroupTagInputRule(maximumCharacters: 4, maximumWords: nil)
        case DesktopLanguage.ja.rawValue:
            return GroupTagInputRule(maximumCharacters: 7, maximumWords: nil)
        case DesktopLanguage.en.rawValue, nil:
            return GroupTagInputRule(maximumCharacters: 20, maximumWords: 2)
        default:
            return GroupTagInputRule(maximumCharacters: 20, maximumWords: 2)
        }
    }

    func normalizedTitle(from rawTitle: String) -> String {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ""
        }

        let constrainedByWords: String
        if let maximumWords {
            constrainedByWords = trimmed
                .split(whereSeparator: \.isWhitespace)
                .prefix(maximumWords)
                .joined(separator: " ")
        } else {
            constrainedByWords = trimmed
        }

        return String(constrainedByWords.prefix(maximumCharacters))
    }
}

enum GroupTagMutationResult: Equatable {
    case added
    case removed
    case duplicate
    case limitReached
    case empty
    case notFound

    func toastMessage(locale: Locale) -> String? {
        switch self {
        case .added, .removed:
            return nil
        case .duplicate:
            return L10n.string("group_tag.toast.duplicate", locale: locale)
        case .limitReached:
            return L10n.string("group_tag.toast.limit", locale: locale)
        case .empty:
            return L10n.string("group_tag.toast.empty", locale: locale)
        case .notFound:
            return L10n.string("group_tag.toast.not_found", locale: locale)
        }
    }
}

enum HomeTagMovePlacement {
    case before
    case after
}

@MainActor
final class GroupTagController {
    struct HomeSnapshot {
        let revision: UInt64
        let availableTags: [GroupTagDisplayItem]
        let tagCountsByID: [String: Int]
        let selectedKey: String?
        let visibleSourceIDs: [String]
        let tagsBySourceID: [String: [GroupTagDisplayItem]]
        let suggestionsBySourceID: [String: [GroupTagDisplayItem]]
        let tagRankByID: [String: Int]

        let visibleSourceIDSet: Set<String>

        init(
            revision: UInt64 = 0,
            availableTags: [GroupTagDisplayItem],
            tagCountsByID: [String: Int],
            selectedKey: String?,
            visibleSourceIDs: [String],
            tagsBySourceID: [String: [GroupTagDisplayItem]],
            suggestionsBySourceID: [String: [GroupTagDisplayItem]],
            tagRankByID: [String: Int],
            visibleSourceIDSet: Set<String>
        ) {
            self.revision = revision
            self.availableTags = availableTags
            self.tagCountsByID = tagCountsByID
            self.selectedKey = selectedKey
            self.visibleSourceIDs = visibleSourceIDs
            self.tagsBySourceID = tagsBySourceID
            self.suggestionsBySourceID = suggestionsBySourceID
            self.tagRankByID = tagRankByID
            self.visibleSourceIDSet = visibleSourceIDSet
        }

        func contains(sourceId: String) -> Bool {
            visibleSourceIDSet.contains(sourceId)
        }
    }

    static let maximumTagCount = 3
    private static let localizedTagIDs = [
        "general",
        "development",
        "design",
        "creation",
        "marketing",
        "research",
        "teamwork",
        "automation",
        "frontend",
        "backend",
        "database",
        "writing",
        "content",
        "video",
        "productivity",
        "education",
        "knowledge",
        "workflow",
        "local-imported",
    ]

    private struct MigrationCacheKey: Equatable {
        let sourceIds: [String]
        let sourceKeys: [String]
        let tagCollection: GroupTagCollection
    }

    private struct FastHomeSnapshotCacheKey: Equatable {
        let sourceIds: [String]
        let sourceKeys: [String]
        let memberSourceIds: [[String]]
        let memberSourceKeys: [[String]]
        let localeIdentifier: String
        let selectedFilterKey: String?
        let tagCollectionRevision: UInt64
    }

    private let state: DesktopAppState
    private let store: DesktopGroupTagStore
    private let recommendationsProvider: () -> [ImportRecommendationEntry]
    private let sourceCanonicalRepo: (String) -> String?
    private let sourceLocator: (String) -> String?
    private let collectionMemberSourceIds: (String) -> [String]
    private let randomAccent: () -> DesktopAccentColor
    private var lastMigrationCacheKey: MigrationCacheKey?
    private var cachedFastHomeSnapshotKey: FastHomeSnapshotCacheKey?
    private var cachedHomeSnapshot: HomeSnapshot?
    private var tagCollectionRevision: UInt64 = 0
    private var lastObservedTagCollection: GroupTagCollection?
    private var snapshotRevisionSeed: UInt64 = 0

    init(
        state: DesktopAppState,
        store: DesktopGroupTagStore,
        recommendationsProvider: @escaping () -> [ImportRecommendationEntry] = { ImportRecommendationLoader.load() },
        sourceCanonicalRepo: @escaping (String) -> String?,
        sourceLocator: @escaping (String) -> String?,
        collectionMemberSourceIds: @escaping (String) -> [String] = { _ in [] },
        randomAccent: @escaping () -> DesktopAccentColor = { DesktopAccentColor.allCases.randomElement() ?? .blue }
    ) {
        self.state = state
        self.store = store
        self.recommendationsProvider = recommendationsProvider
        self.sourceCanonicalRepo = sourceCanonicalRepo
        self.sourceLocator = sourceLocator
        self.collectionMemberSourceIds = collectionMemberSourceIds
        self.randomAccent = randomAccent
    }

    func resolvedTags(forSourceId sourceId: String, locale: Locale) -> [GroupTagDisplayItem] {
        resolvedTags(forSourceId: sourceId, locale: locale, skipMigration: false)
    }

    private func resolvedTags(
        forSourceId sourceId: String,
        locale: Locale,
        skipMigration: Bool
    ) -> [GroupTagDisplayItem] {
        resolvedTagPreferences(
            forSourceId: sourceId,
            locale: locale,
            visitedSourceIds: [],
            skipMigration: skipMigration
        )
            .prefix(Self.maximumTagCount)
            .map { preference in
                GroupTagDisplayItem(
                    id: Self.tagKey(for: preference),
                    title: Self.displayTitle(for: preference, locale: locale),
                    accent: preference.accent
                )
            }
    }

    private func resolvedTagPreferences(
        forSourceId sourceId: String,
        locale: Locale,
        visitedSourceIds: Set<String>,
        skipMigration: Bool = false
    ) -> [GroupTagPreference] {
        guard !visitedSourceIds.contains(sourceId) else {
            return []
        }

        let memberSourceIds = normalizedSourceIds(collectionMemberSourceIds(sourceId))
        guard !memberSourceIds.isEmpty else {
            if !skipMigration {
                migrateTagsIfNeeded(forSourceIds: [sourceId])
            }
            return savedTagPreferences(forSourceId: sourceId, locale: locale)
        }

        if !skipMigration {
            migrateTagsIfNeeded(forSourceIds: memberSourceIds)
        }
        var merged: [GroupTagPreference] = []
        var seenTagKeys = Set<String>()
        var nextVisited = visitedSourceIds
        nextVisited.insert(sourceId)
        for memberSourceId in memberSourceIds {
            for preference in resolvedTagPreferences(
                forSourceId: memberSourceId,
                locale: locale,
                visitedSourceIds: nextVisited,
                skipMigration: skipMigration
            ) {
                if seenTagKeys.insert(Self.tagKey(for: preference)).inserted {
                    merged.append(preference)
                }
                if merged.count == Self.maximumTagCount {
                    return merged
                }
            }
        }
        return merged
    }

    func homeSnapshot(sourceIds: [String], locale: Locale) -> HomeSnapshot {
        let currentTagCollection = state.groupTags.tagCollection
        if lastObservedTagCollection != currentTagCollection {
            lastObservedTagCollection = currentTagCollection
            tagCollectionRevision &+= 1
        }
        let sourceKeys = sourceIds.map { groupKey(forSourceId: $0) }
        let memberLists = sourceIds.map { normalizedSourceIds(collectionMemberSourceIds($0)) }
        let memberKeyLists = memberLists.map { members in members.map { groupKey(forSourceId: $0) } }
        let fastKey = FastHomeSnapshotCacheKey(
            sourceIds: sourceIds,
            sourceKeys: sourceKeys,
            memberSourceIds: memberLists,
            memberSourceKeys: memberKeyLists,
            localeIdentifier: locale.identifier,
            selectedFilterKey: state.groupTags.selectedHomeFilterKey,
            tagCollectionRevision: tagCollectionRevision
        )
        if cachedFastHomeSnapshotKey == fastKey, let cachedHomeSnapshot {
            return cachedHomeSnapshot
        }

        let allMigrationSourceIds = sourceIds + memberLists.flatMap { $0 }
        migrateTagsIfNeeded(forSourceIds: allMigrationSourceIds)
        migrateTagOrderingIfNeeded(locale: locale)
        var tagsBySourceID: [String: [GroupTagDisplayItem]] = [:]
        tagsBySourceID.reserveCapacity(sourceIds.count)

        var availableTags: [GroupTagDisplayItem] = []
        var tagCountsByID: [String: Int] = [:]
        var seenTagIDs = Set<String>()

        for sourceId in sourceIds {
            let tags = resolvedTags(forSourceId: sourceId, locale: locale, skipMigration: true)
            tagsBySourceID[sourceId] = tags

            for item in tags {
                tagCountsByID[item.id, default: 0] += 1
                if seenTagIDs.insert(item.id).inserted {
                    availableTags.append(item)
                }
            }
        }

        let orderedTags = reconciledAvailableTags(
            availableTags,
            tagCountsByID: tagCountsByID
        )
        let tagRankByID = Dictionary(uniqueKeysWithValues: orderedTags.enumerated().map { index, item in
            (item.id, index)
        })

        let selectedKey: String?
        if let selected = state.groupTags.selectedHomeFilterKey,
           seenTagIDs.contains(selected) {
            selectedKey = selected
        } else {
            selectedKey = nil
        }

        let visibleSourceIDs = sourceIds.filter { sourceId in
            guard let selectedKey else {
                return true
            }

            return tagsBySourceID[sourceId, default: []].contains(where: { $0.id == selectedKey })
        }
        let visibleSourceIDSet = Set(visibleSourceIDs)

        var suggestionsBySourceID: [String: [GroupTagDisplayItem]] = [:]
        suggestionsBySourceID.reserveCapacity(sourceIds.count)
        for sourceId in sourceIds {
            let currentTagIDs = Set(tagsBySourceID[sourceId, default: []].map(\.id))
            suggestionsBySourceID[sourceId] = currentTagIDs.count < Self.maximumTagCount
                ? orderedTags.filter { !currentTagIDs.contains($0.id) }
                : []
        }

        snapshotRevisionSeed &+= 1
        let snapshot = HomeSnapshot(
            revision: snapshotRevisionSeed,
            availableTags: orderedTags,
            tagCountsByID: tagCountsByID,
            selectedKey: selectedKey,
            visibleSourceIDs: visibleSourceIDs,
            tagsBySourceID: tagsBySourceID,
            suggestionsBySourceID: suggestionsBySourceID,
            tagRankByID: tagRankByID,
            visibleSourceIDSet: visibleSourceIDSet
        )
        let finalTagCollection = state.groupTags.tagCollection
        if lastObservedTagCollection != finalTagCollection {
            lastObservedTagCollection = finalTagCollection
            tagCollectionRevision &+= 1
        }
        cachedFastHomeSnapshotKey = FastHomeSnapshotCacheKey(
            sourceIds: sourceIds,
            sourceKeys: sourceKeys,
            memberSourceIds: memberLists,
            memberSourceKeys: memberKeyLists,
            localeIdentifier: locale.identifier,
            selectedFilterKey: state.groupTags.selectedHomeFilterKey,
            tagCollectionRevision: tagCollectionRevision
        )
        cachedHomeSnapshot = snapshot
        return snapshot
    }

    func availableHomeTags(sourceIds: [String], locale: Locale) -> [GroupTagDisplayItem] {
        homeSnapshot(sourceIds: sourceIds, locale: locale).availableTags
    }

    func effectiveSelectedHomeFilterKey(sourceIds: [String], locale: Locale) -> String? {
        homeSnapshot(sourceIds: sourceIds, locale: locale).selectedKey
    }

    func setSelectedHomeFilterKey(_ key: String?) {
        state.groupTags.selectedHomeFilterKey = key
    }

    func matchesHomeFilter(sourceId: String, sourceIds: [String], locale: Locale) -> Bool {
        homeSnapshot(sourceIds: sourceIds, locale: locale).visibleSourceIDSet.contains(sourceId)
    }

    func tagSuggestions(sourceIds: [String], excluding sourceId: String, locale: Locale) -> [GroupTagDisplayItem] {
        homeSnapshot(sourceIds: sourceIds, locale: locale).suggestionsBySourceID[sourceId] ?? []
    }

    func resolvedTags(forSourceIds sourceIds: [String], locale: Locale) -> [GroupTagDisplayItem] {
        var seenIds = Set<String>()
        var combined: [GroupTagDisplayItem] = []
        for sourceId in sourceIds {
            for item in resolvedTags(forSourceId: sourceId, locale: locale) {
                if seenIds.insert(item.id).inserted {
                    combined.append(item)
                }
            }
        }
        return combined
    }

    func tagSuggestions(sourceIds allSourceIds: [String], forMemberSourceIds memberSourceIds: [String], locale: Locale) -> [GroupTagDisplayItem] {
        let available = homeSnapshot(sourceIds: allSourceIds, locale: locale).availableTags
        guard !memberSourceIds.isEmpty else { return available }
        let tagsPerMember = memberSourceIds.map { Set(resolvedTags(forSourceId: $0, locale: locale).map(\.id)) }
        return available.filter { candidate in
            !tagsPerMember.allSatisfy { $0.contains(candidate.id) }
        }
    }

    func canAddTag(forSourceId sourceId: String, locale: Locale) -> Bool {
        resolvedTags(forSourceId: sourceId, locale: locale).count < Self.maximumTagCount
    }

    func canAddTag(forSourceIds sourceIds: [String], locale: Locale) -> Bool {
        sourceIds.contains { canAddTag(forSourceId: $0, locale: locale) }
    }

    func hasTags(forSourceId sourceId: String, locale: Locale) -> Bool {
        !resolvedTags(forSourceId: sourceId, locale: locale).isEmpty
    }

    func addCustomTag(
        _ rawTitle: String,
        accent: DesktopAccentColor?,
        toSourceId sourceId: String,
        locale: Locale
    ) -> GroupTagMutationResult {
        guard canAddTag(forSourceId: sourceId, locale: locale) else {
            return .limitReached
        }

        let normalized = Self.normalizedTagInput(rawTitle, locale: locale)
        guard !normalized.title.isEmpty else {
            return .empty
        }

        let key = groupKey(forSourceId: sourceId)
        var current = savedTagPreferences(forSourceId: sourceId, locale: locale)
        let existingIdentities = Set(current.flatMap(Self.tagIdentities))
        let candidateIdentities = Self.tagIdentities(
            forTitle: normalized.title,
            tagId: normalized.tagId
        )
        guard existingIdentities.isDisjoint(with: candidateIdentities) else {
            return .duplicate
        }

        current.append(
            GroupTagPreference(
                title: normalized.title,
                accentRawValue: (accent ?? randomAccent()).rawValue,
                tagId: normalized.tagId
            )
        )
        state.groupTags.tagCollection.tagsByGroupKey[key] = Array(current.prefix(Self.maximumTagCount))
        store.saveTagCollection(state.groupTags.tagCollection)
        return .added
    }

    func addCustomTag(
        _ rawTitle: String,
        accent: DesktopAccentColor?,
        toSourceIds sourceIds: [String],
        locale: Locale
    ) -> GroupTagMutationResult {
        let uniqueIds = Array(NSOrderedSet(array: sourceIds).compactMap { $0 as? String })
        guard !uniqueIds.isEmpty else { return .notFound }

        let normalized = Self.normalizedTagInput(rawTitle, locale: locale)
        guard !normalized.title.isEmpty else {
            return .empty
        }

        let resolvedAccent = accent ?? randomAccent()
        let candidateIdentities = Self.tagIdentities(
            forTitle: normalized.title,
            tagId: normalized.tagId
        )

        // Materialize all member entries up front so `savedTagPreferences` reloads
        // cannot overwrite earlier in-memory batch mutations before we save.
        let initialEntries: [(key: String, tags: [GroupTagPreference])] = uniqueIds.map { sourceId in
            (groupKey(forSourceId: sourceId), savedTagPreferences(forSourceId: sourceId, locale: locale))
        }

        var addedCount = 0
        var duplicateCount = 0
        var limitReachedCount = 0

        for entry in initialEntries {
            var current = entry.tags
            let existingIdentities = Set(current.flatMap(Self.tagIdentities))
            if !existingIdentities.isDisjoint(with: candidateIdentities) {
                duplicateCount += 1
                continue
            }
            if current.count >= Self.maximumTagCount {
                limitReachedCount += 1
                continue
            }
            current.append(
                GroupTagPreference(
                    title: normalized.title,
                    accentRawValue: resolvedAccent.rawValue,
                    tagId: normalized.tagId
                )
            )
            state.groupTags.tagCollection.tagsByGroupKey[entry.key] = Array(current.prefix(Self.maximumTagCount))
            addedCount += 1
        }

        if addedCount > 0 {
            store.saveTagCollection(state.groupTags.tagCollection)
            return .added
        }
        if duplicateCount == uniqueIds.count {
            return .duplicate
        }
        if limitReachedCount > 0 {
            return .limitReached
        }
        return .duplicate
    }

    func removeCustomTag(_ tagID: String, fromSourceId sourceId: String, locale: Locale) -> GroupTagMutationResult {
        let key = groupKey(forSourceId: sourceId)
        let current = savedTagPreferences(forSourceId: sourceId, locale: locale)
        let next = current.filter { Self.tagKey(for: $0) != tagID }

        guard next.count != current.count else {
            return .notFound
        }

        state.groupTags.tagCollection.tagsByGroupKey[key] = next
        store.saveTagCollection(state.groupTags.tagCollection)
        return .removed
    }

    func removeCustomTag(_ tagID: String, fromSourceIds sourceIds: [String], locale: Locale) -> GroupTagMutationResult {
        let uniqueIds = Array(NSOrderedSet(array: sourceIds).compactMap { $0 as? String })
        guard !uniqueIds.isEmpty else { return .notFound }

        let initialEntries: [(key: String, tags: [GroupTagPreference])] = uniqueIds.map { sourceId in
            (groupKey(forSourceId: sourceId), savedTagPreferences(forSourceId: sourceId, locale: locale))
        }

        var removedCount = 0
        for entry in initialEntries {
            let next = entry.tags.filter { Self.tagKey(for: $0) != tagID }
            guard next.count != entry.tags.count else { continue }
            state.groupTags.tagCollection.tagsByGroupKey[entry.key] = next
            removedCount += 1
        }

        guard removedCount > 0 else {
            return .notFound
        }
        store.saveTagCollection(state.groupTags.tagCollection)
        return .removed
    }

    func hasCustomHomeTagOrder() -> Bool {
        state.groupTags.tagCollection.orderingMode == .custom
            || (
                state.groupTags.tagCollection.orderingMode == .defaultCount
                    && !state.groupTags.tagCollection.orderedTagKeys.isEmpty
            )
    }

    func resetHomeTagOrder() {
        state.groupTags.tagCollection.orderingMode = .defaultCount
        state.groupTags.tagCollection.orderedTagKeys = []
        state.groupTags.tagCollection.schemaVersion = GroupTagCollection.currentSchemaVersion
        store.saveTagCollection(state.groupTags.tagCollection)
    }

    func moveHomeTag(
        sourceTagID: String,
        targetTagID: String,
        placement: HomeTagMovePlacement,
        visibleTagIDs: [String]? = nil
    ) {
        guard sourceTagID != targetTagID else {
            return
        }

        var ordered = visibleTagIDs ?? state.groupTags.tagCollection.orderedTagKeys
        guard let sourceIndex = ordered.firstIndex(of: sourceTagID),
              let targetIndex = ordered.firstIndex(of: targetTagID) else {
            return
        }

        let source = ordered.remove(at: sourceIndex)
        let adjustedTargetIndex = ordered.firstIndex(of: targetTagID) ?? targetIndex
        let insertionIndex = placement == .before ? adjustedTargetIndex : adjustedTargetIndex + 1
        ordered.insert(source, at: min(insertionIndex, ordered.count))
        state.groupTags.tagCollection.orderedTagKeys = ordered
        state.groupTags.tagCollection.orderingMode = .custom
        state.groupTags.tagCollection.schemaVersion = GroupTagCollection.currentSchemaVersion
        store.saveTagCollection(state.groupTags.tagCollection)
    }

    static func inputRule(for locale: Locale) -> GroupTagInputRule {
        GroupTagInputRule.forLocale(locale)
    }

    static func normalizedInputTitle(_ rawTitle: String, locale: Locale) -> String {
        normalizedTagInput(rawTitle, locale: locale).title
    }

    private func savedTagPreferences(forSourceId sourceId: String, locale: Locale) -> [GroupTagPreference] {
        let key = groupKey(forSourceId: sourceId)
        if let stored = state.groupTags.tagCollection.tagsByGroupKey[key] {
            return Array(stored.prefix(Self.maximumTagCount))
        }

        // The in-memory collection can be older than another desktop package's
        // shared-suite write. Reload before initializing a missing key so a
        // stale empty snapshot cannot erase the latest tag collection.
        let latestCollection = store.loadTagCollection()
        if let stored = latestCollection.tagsByGroupKey[key] {
            state.groupTags.tagCollection = latestCollection
            return Array(stored.prefix(Self.maximumTagCount))
        }

        let defaults = Array(
            (presetTags(
                canonicalRepo: sourceCanonicalRepo(sourceId),
                locator: sourceLocator(sourceId),
                locale: locale
            ) ?? []).prefix(Self.maximumTagCount)
        )
        var nextCollection = latestCollection
        nextCollection.tagsByGroupKey[key] = defaults
        state.groupTags.tagCollection = nextCollection
        store.saveTagCollection(nextCollection)
        return defaults
    }

    private func groupKey(forSourceId sourceId: String) -> String {
        if let canonicalRepo = ImportRepositoryIdentity.normalizedGitHubRepo(sourceCanonicalRepo(sourceId))
            ?? ImportRepositoryIdentity.normalizedGitHubRepo(sourceLocator(sourceId)) {
            return "repo:\(canonicalRepo)"
        }

        if let locator = Self.normalizedGroupKeyMaterial(sourceLocator(sourceId)) {
            return "locator:\(locator)"
        }

        return "source:\(Self.normalizedKey(sourceId))"
    }

    private func normalizedSourceIds(_ sourceIds: [String]) -> [String] {
        var normalized: [String] = []
        var seen = Set<String>()
        for sourceId in sourceIds {
            let trimmed = sourceId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else {
                continue
            }
            normalized.append(trimmed)
        }
        return normalized
    }

    private func migrateTagsIfNeeded(forSourceIds sourceIds: [String]) {
        guard !sourceIds.isEmpty else { return }
        let sourceKeys = sourceIds.map { groupKey(forSourceId: $0) }
        let migrationKey = MigrationCacheKey(
            sourceIds: sourceIds,
            sourceKeys: sourceKeys,
            tagCollection: state.groupTags.tagCollection
        )
        if lastMigrationCacheKey == migrationKey {
            return
        }

        let identities = zip(sourceIds, sourceKeys).map { sourceId, currentKey in
            GroupTagMigration.sourceIdentity(
                sourceId: sourceId,
                currentKey: currentKey,
                sourceLocator: sourceLocator(sourceId),
                sourceCanonicalRepo: sourceCanonicalRepo(sourceId)
            )
        }
        let migrated = GroupTagMigration.migrateGroupKeys(
            in: state.groupTags.tagCollection,
            sourceIdentities: identities
        )
        guard migrated != state.groupTags.tagCollection else {
            lastMigrationCacheKey = migrationKey
            return
        }

        state.groupTags.tagCollection = migrated
        lastMigrationCacheKey = MigrationCacheKey(
            sourceIds: sourceIds,
            sourceKeys: sourceKeys,
            tagCollection: migrated
        )
        store.saveTagCollection(migrated)
    }

    private func reconciledAvailableTags(
        _ tags: [GroupTagDisplayItem],
        tagCountsByID: [String: Int]
    ) -> [GroupTagDisplayItem] {
        let tagsByID = Dictionary(uniqueKeysWithValues: tags.map { ($0.id, $0) })
        let existingGlobalTagIDs = Set(
            state.groupTags.tagCollection.tagsByGroupKey.values
                .flatMap { $0.map(Self.tagKey) }
        )
        let currentOrder = state.groupTags.tagCollection.orderedTagKeys.filter { existingGlobalTagIDs.contains($0) }
        let orderedVisible = currentOrder.compactMap { tagsByID[$0] }
        let orderedVisibleIDs = Set(orderedVisible.map(\.id))
        let appended = tags
            .filter { !orderedVisibleIDs.contains($0.id) }
            .sorted { Self.sortTags($0, $1, tagCountsByID: tagCountsByID) }
        let countOrderedTags = tags.sorted {
            Self.sortTags($0, $1, tagCountsByID: tagCountsByID)
        }
        if state.groupTags.tagCollection.orderingMode == .defaultCount,
           !state.groupTags.tagCollection.orderedTagKeys.isEmpty {
            state.groupTags.tagCollection.orderingMode = .custom
            store.saveTagCollection(state.groupTags.tagCollection)
        }
        let effectiveMode = state.groupTags.tagCollection.orderingMode
        let result: [GroupTagDisplayItem]
        let reconciledOrder: [String]

        switch effectiveMode {
        case .custom:
            result = orderedVisible + appended
            reconciledOrder = currentOrder + appended.map(\.id)
        case .defaultCount:
            result = countOrderedTags
            reconciledOrder = state.groupTags.tagCollection.orderedTagKeys
        case .legacy:
            result = countOrderedTags
            reconciledOrder = state.groupTags.tagCollection.orderedTagKeys
        }

        if reconciledOrder != state.groupTags.tagCollection.orderedTagKeys {
            state.groupTags.tagCollection.orderedTagKeys = reconciledOrder
            store.saveTagCollection(state.groupTags.tagCollection)
        }

        return result
    }

    private func migrateTagOrderingIfNeeded(locale: Locale) {
        guard state.groupTags.tagCollection.orderingMode == .legacy
            || state.groupTags.tagCollection.schemaVersion < GroupTagCollection.currentSchemaVersion
        else {
            return
        }

        let allTagsByID = Dictionary(
            state.groupTags.tagCollection.tagsByGroupKey.values
                .flatMap { $0 }
                .map { preference in
                    (
                        Self.tagKey(for: preference),
                        GroupTagDisplayItem(
                            id: Self.tagKey(for: preference),
                            title: Self.displayTitle(for: preference, locale: locale),
                            accent: preference.accent
                        )
                    )
                },
            uniquingKeysWith: { first, _ in first }
        )
        let historicalDefaultOrder = allTagsByID.values
            .sorted(by: Self.sortTagsByTitle)
            .map(\.id)
        let savedOrder = state.groupTags.tagCollection.orderedTagKeys.filter {
            allTagsByID[$0] != nil
        }
        let mode: TagOrderingMode = savedOrder.isEmpty || savedOrder == historicalDefaultOrder
            ? .defaultCount
            : .custom

        state.groupTags.tagCollection.schemaVersion = GroupTagCollection.currentSchemaVersion
        state.groupTags.tagCollection.orderingMode = mode
        if mode == .defaultCount {
            state.groupTags.tagCollection.orderedTagKeys = []
        }
        store.saveTagCollection(state.groupTags.tagCollection)
    }

    private func presetTags(canonicalRepo: String?, locator: String?, locale: Locale) -> [GroupTagPreference]? {
        guard let recommendation = matchingRecommendation(canonicalRepo: canonicalRepo, locator: locator) else {
            return nil
        }

        let tagId = recommendation.primaryTagId
        return [
            GroupTagPreference(
                title: L10n.string("import.recommendation.tag.\(tagId)", locale: locale),
                accentRawValue: SharedGroupCard.recommendationBadgeAccent(tagId: tagId).rawValue,
                tagId: tagId
            )
        ]
    }

    private func matchingRecommendation(canonicalRepo: String?, locator: String?) -> ImportRecommendationEntry? {
        let sourceRepoAliases = Set([
            ImportRepositoryIdentity.normalizedGitHubRepo(canonicalRepo),
            ImportRepositoryIdentity.normalizedGitHubRepo(locator),
        ].compactMap { $0 })

        if !sourceRepoAliases.isEmpty,
           let recommendation = recommendationsProvider().first(where: { entry in
               let entryRepoAliases = Set([
                   ImportRepositoryIdentity.normalizedGitHubRepo(entry.canonicalRepo),
                   ImportRepositoryIdentity.normalizedGitHubRepo(entry.locator),
               ].compactMap { $0 })
               return !sourceRepoAliases.isDisjoint(with: entryRepoAliases)
           }) {
            return recommendation
        }

        let normalizedCanonicalRepo = Self.normalizedGroupKeyMaterial(canonicalRepo) ?? ""
        let normalizedLocator = Self.normalizedGroupKeyMaterial(locator) ?? ""

        return recommendationsProvider().first { entry in
            let entryRepo = Self.normalizedGroupKeyMaterial(entry.canonicalRepo) ?? ""
            let entryLocator = Self.normalizedGroupKeyMaterial(entry.locator) ?? ""
            return (!normalizedCanonicalRepo.isEmpty && (entryRepo == normalizedCanonicalRepo || entryLocator == normalizedCanonicalRepo))
                || (!normalizedLocator.isEmpty && (entryRepo == normalizedLocator || entryLocator == normalizedLocator))
        }
    }

    private static func sortTags(
        _ lhs: GroupTagDisplayItem,
        _ rhs: GroupTagDisplayItem,
        tagCountsByID: [String: Int]
    ) -> Bool {
        let leftCount = tagCountsByID[lhs.id, default: 0]
        let rightCount = tagCountsByID[rhs.id, default: 0]
        if leftCount != rightCount {
            return leftCount > rightCount
        }
        return sortTagsByTitle(lhs, rhs)
    }

    private static func sortTagsByTitle(_ lhs: GroupTagDisplayItem, _ rhs: GroupTagDisplayItem) -> Bool {
        return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
    }

    private static func normalizedTagInput(_ rawTitle: String, locale: Locale) -> (title: String, tagId: String?) {
        let title = inputRule(for: locale).normalizedTitle(from: rawTitle)
        guard !title.isEmpty else {
            return ("", nil)
        }

        if let tagId = matchingLocalizedTagID(for: title) {
            return (localizedTitle(forTagID: tagId, locale: locale), tagId)
        }

        return (title, nil)
    }

    private static func matchingLocalizedTagID(for rawTitle: String) -> String? {
        let normalizedTitle = normalizedKey(rawTitle)
        guard !normalizedTitle.isEmpty else {
            return nil
        }

        for tagId in localizedTagIDs {
            for localeIdentifier in [DesktopLanguage.en.rawValue, DesktopLanguage.zhHans.rawValue, DesktopLanguage.ja.rawValue] {
                let localized = L10n.string(
                    "import.recommendation.tag.\(tagId)",
                    locale: Locale(identifier: localeIdentifier)
                )
                if normalizedKey(localized) == normalizedTitle {
                    return tagId
                }
            }
        }

        return nil
    }

    private static func localizedTitle(forTagID tagId: String, locale: Locale) -> String {
        L10n.string("import.recommendation.tag.\(tagId)", locale: locale)
    }

    private static func displayTitle(for preference: GroupTagPreference, locale: Locale) -> String {
        guard let tagId = preference.tagId else {
            return preference.title
        }
        let key = "import.recommendation.tag.\(tagId)"
        let localized = L10n.string(key, locale: locale)
        return localized == key ? preference.title : localized
    }

    private static func tagIdentities(_ preference: GroupTagPreference) -> [String] {
        tagIdentities(forTitle: preference.title, tagId: preference.tagId)
    }

    private static func tagIdentities(forTitle title: String, tagId: String?) -> [String] {
        var identities = [normalizedKey(title)]
        if let tagId {
            identities.append("preset:\(tagId)")
        }
        return identities
    }

    private static func normalizedKey(_ value: String?) -> String {
        (value ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private static func normalizedGroupKeyMaterial(_ value: String?) -> String? {
        let normalized = (value ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
        return normalized.isEmpty ? nil : normalized
    }

    private static func tagKey(for preference: GroupTagPreference) -> String {
        preference.tagId.map { "preset:\($0)" } ?? "custom:\(normalizedKey(preference.title))"
    }
}
