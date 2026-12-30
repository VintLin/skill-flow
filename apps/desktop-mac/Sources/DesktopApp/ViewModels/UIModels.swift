import Foundation

func usageColorIndex(for value: String) -> Int {
    var hash: UInt64 = 2_166_136_261
    for scalar in value.unicodeScalars {
        hash ^= UInt64(scalar.value)
        hash &*= 16_777_619
    }
    return Int(hash & UInt64(Int.max))
}

enum SourceRemovalDisposition: String, Sendable, Equatable {
    case backup = "backup"
    case restoreOriginal = "restore-original"
    case trash = "trash"
}

enum Page: Equatable {
    case home
    case importPage
    case virtualGroupOrganizer(selectedGroupId: String? = nil)
    case usage
    case settings
    case detail(sourceId: String)
}

enum LoadState: Equatable {
    case idle
    case loading
    case ready
    case failed(String)
}

enum Section: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case sources = "Sources"
    case skills = "Skills"
    case targets = "Targets"
    case deployments = "Deployments"
    case doctor = "Doctor"
    case activity = "Activity"
    case settings = "Settings"

    var id: String { rawValue }
}

enum PageViewState {
    case loading
    case empty
    case error(String)
    case partial
    case success
}

enum SavePhase: String, Equatable {
    case idle
    case saving
    case pending
    case saved
    case failed
    case conflicted
    case readOnly
}

struct SaveState: Equatable {
    var phase: SavePhase
    var detail: String?

    init(phase: SavePhase, detail: String?) {
        self.phase = phase
        self.detail = detail
    }

    init(groupConfigurationPhase: GroupConfiguration.Phase, detail: String?) {
        switch groupConfigurationPhase {
        case .idle:
            phase = .idle
        case .saving:
            phase = .saving
        case .pending:
            phase = .pending
        case .saved:
            phase = .saved
        case .failed:
            phase = .failed
        case .conflicted:
            phase = .conflicted
        case .readOnly:
            phase = .readOnly
        }
        self.detail = detail
    }
}

enum ToastStyle {
    case loading
    case success
    case neutral
    case error
}

enum PresentationText: Equatable {
    case plain(String)
    case localized(String, [String] = [])

    func resolve(locale: Locale) -> String {
        switch self {
        case .plain(let value):
            return value
        case .localized(let key, let arguments):
            return L10n.string(key, locale: locale, arguments: arguments.map { $0 as CVarArg })
        }
    }

    static var presentationLocale: Locale {
        let rawValue = UserDefaults.standard.string(forKey: DesktopLanguage.storageKey) ?? DesktopLanguage.system.rawValue
        return DesktopLanguage(storageValue: rawValue).locale
    }
}

enum HealthStatus: Equatable {
    case unknown
    case healthy
    case warnings
    case error

    var menuIconSystemName: String {
        switch self {
        case .healthy:
            return "checkmark.circle"
        case .warnings:
            return "exclamationmark.triangle"
        case .error:
            return "xmark.circle"
        case .unknown:
            return "circle"
        }
    }
}

struct ToastState: Identifiable, Equatable {
    let id: UUID
    let style: ToastStyle
    let text: PresentationText

    var message: String {
        text.resolve(locale: PresentationText.presentationLocale)
    }

    init(id: UUID = UUID(), style: ToastStyle, message: String) {
        self.id = id
        self.style = style
        self.text = .plain(message)
    }

    init(id: UUID = UUID(), style: ToastStyle, text: PresentationText) {
        self.id = id
        self.style = style
        self.text = text
    }
}

struct TargetOption: Identifiable {
    let id: String
    let label: String
}

struct HomeAgentFilterOption: Identifiable, Equatable {
    let id: String
    let label: String
    let enabledGroupCount: Int
}

struct HomeSidebarFilterOption: Identifiable, Equatable {
    let id: String
    let count: Int
}

enum CollectionValidationResult: Equatable {
    case valid
    case nameRequired
    case skillsRequired
    case groupsRequired
}

struct CollectionSkillOption: Identifiable, Equatable {
    let id: String
    let sourceId: String
    let sourceTitle: String
    let sourceSubtitle: String
    let leafId: String
    let title: String
    let isEnabled: Bool
}

struct CollectionSourceOption: Identifiable, Equatable {
    let id: String
    let title: String
    let sourceSubtitle: String
    let skillCount: Int
    let isCollection: Bool
}

struct CollectionEditorOptions: Equatable {
    let skillOptions: [CollectionSkillOption]
    let mergeSourceOptions: [CollectionSourceOption]
    let restoreSourceOptions: [CollectionSourceOption]
}

enum UsageRangePresetViewData: String, CaseIterable, Identifiable {
    case today
    case twentyFourHours = "24h"
    case sevenDays = "7d"
    case thirtyDays = "30d"
    case ninetyDays = "90d"
    case custom

    var id: String { rawValue }

    var localizationKey: String {
        switch self {
        case .today: return "usage.range.today"
        case .twentyFourHours: return "usage.range.24_hours"
        case .sevenDays: return "usage.range.7_days"
        case .thirtyDays: return "usage.range.30_days"
        case .ninetyDays: return "usage.range.90_days"
        case .custom: return "usage.range.custom"
        }
    }
}

enum UsageChartSelectionViewData: Equatable {
    case all
    case skill(String)
    case agent(String)
}

struct UsageSnapshotViewData: Equatable {
    let generatedAt: String
    let rangeLabel: String
    let rangePreset: UsageRangePresetViewData
    let kpis: UsageKpisViewData
    let topSkills: [UsageTopSkillViewData]
    let topAgents: [UsageTopAgentViewData]
    let dailySeries: [UsageDailyActivityViewData]
    let timeBuckets: [UsageTimeBucketViewData]
    let hourlyActivity: [UsageHourlyActivityViewData]
    let skillAgentMatrix: [UsageSkillAgentMatrixViewData]
    let recentObservations: [UsageRecentObservationViewData]
    let agentCoverage: [UsageAgentCoverageViewData]
    let chartSkillsTruncated: Bool
    let matrixTruncated: Bool

    func chartData(for selection: UsageChartSelectionViewData) -> UsageChartViewData {
        let labels = timeBuckets.map(\.label)
        let candidateRows: [(id: String, label: String, count: Int)]
        switch selection {
        case .all:
            candidateRows = allChartSkillRows()
        case .skill(let skillKey):
            candidateRows = agentRows(for: skillKey).map { (id: $0.id, label: $0.agent, count: $0.observedUses) }
        case .agent(let agent):
            candidateRows = skillRows(for: agent).map { (id: $0.id, label: $0.skillLabel, count: $0.observedUses) }
        }
        let rows = Array(candidateRows.prefix(20))

        let series = rows.enumerated().map { index, row in
            let values = timeBuckets.map { bucket -> Int in
                switch selection {
                case .all:
                    return bucket.bySkill.first(where: { $0.id == row.id })?.observedUses ?? 0
                case .skill(let skillKey):
                    return bucket.bySkillAgent.first(where: { $0.skillKey == skillKey && $0.agent == row.id })?.observedUses ?? 0
                case .agent(let agent):
                    return bucket.bySkillAgent.first(where: { $0.skillKey == row.id && $0.agent == agent })?.observedUses ?? 0
                }
            }
            return UsageChartSeriesViewData(
                id: row.id,
                label: row.label,
                values: values,
                colorIndex: usageColorIndex(for: row.id),
                agentIdentityTargetId: {
                    if case .skill = selection { return row.id }
                    return nil
                }()
            )
        }
        let totals = timeBuckets.indices.map { index in
            series.reduce(0) { total, item in
                total + (index < item.values.count ? item.values[index] : 0)
            }
        }
        return UsageChartViewData(labels: labels, series: series, totals: totals)
    }

    private func allChartSkillRows() -> [(id: String, label: String, count: Int)] {
        var counts: [String: (label: String, count: Int)] = [:]
        for bucket in timeBuckets {
            for item in bucket.bySkill {
                let current = counts[item.id]
                counts[item.id] = (label: current?.label ?? item.skillLabel, count: (current?.count ?? 0) + item.observedUses)
            }
        }
        var ranked: [(id: String, label: String, count: Int)] = counts.map { entry in
            (id: entry.key, label: entry.value.label, count: entry.value.count)
        }
        ranked.sort { left, right in
            left.count > right.count || (left.count == right.count && left.label < right.label)
        }
        let topIds = Set(topSkills.map(\.id))
        let topRows = topSkills.compactMap { skill in
            counts[skill.id].map { (id: skill.id, label: skill.skillLabel, count: $0.count) }
        }
        return topRows + ranked.filter { !topIds.contains($0.id) }
    }

    func skillRows(for agent: String? = nil) -> [UsageTopSkillViewData] {
        guard let agent else { return topSkills }
        let grouped = Dictionary(grouping: skillAgentMatrix.filter { $0.agent == agent }, by: \.skillKey)
        return grouped.map { key, entries in
            let source = topSkills.first(where: { $0.id == key })
            return UsageTopSkillViewData(
                id: key,
                skillLabel: source?.skillLabel
                    ?? entries.first?.skillLabel
                    ?? PresentationText.localized("usage.fallback.unmatched_skill").resolve(locale: PresentationText.presentationLocale),
                observedUses: entries.reduce(0) { $0 + $1.observedUses },
                activeAgentCount: 1,
                activeProjectCount: source?.activeProjectCount ?? 0,
                lastObservedAt: source?.lastObservedAt,
                inventoryStatus: source?.inventoryStatus ?? "unknown"
            )
        }.sorted { $0.observedUses > $1.observedUses || ($0.observedUses == $1.observedUses && $0.skillLabel < $1.skillLabel) }
    }

    func agentRows(for skillKey: String? = nil) -> [UsageTopAgentViewData] {
        guard let skillKey else { return topAgents }
        let grouped = Dictionary(grouping: skillAgentMatrix.filter { $0.skillKey == skillKey }, by: \.agent)
        return grouped.map { agent, entries in
            let source = topAgents.first(where: { $0.id == agent })
            return UsageTopAgentViewData(
                id: agent,
                agent: agent,
                observedUses: entries.reduce(0) { $0 + $1.observedUses },
                activeSkills: 1,
                activeProjects: source?.activeProjects ?? 0,
                lastObservedAt: source?.lastObservedAt
            )
        }.sorted { $0.observedUses > $1.observedUses || ($0.observedUses == $1.observedUses && $0.agent < $1.agent) }
    }
}

struct UsageDailyActivityViewData: Identifiable, Equatable {
    var id: String { date }
    let date: String
    let observedUses: Int
}

struct UsageKpisViewData: Equatable {
    let observedUses: Int
    let activeSkills: Int
    let activeAgents: Int
    let activeProjects: Int
    let lastObservedAt: String?
    let inferredSignals: Int
    let totalSkills: Int
    let usedSkills: Int
    let skillRuns: Int
    let chatRecords: Int
}

struct UsageTopSkillViewData: Identifiable, Equatable {
    let id: String
    let skillLabel: String
    let observedUses: Int
    let activeAgentCount: Int
    let activeProjectCount: Int
    let lastObservedAt: String?
    let inventoryStatus: String
}

struct UsageTopAgentViewData: Identifiable, Equatable {
    let id: String
    let agent: String
    let observedUses: Int
    let activeSkills: Int
    let activeProjects: Int
    let lastObservedAt: String?
}

struct UsageSkillSeriesViewData: Identifiable, Equatable {
    let id: String
    let skillLabel: String
    let observedUses: Int
}

struct UsageAgentSeriesViewData: Identifiable, Equatable {
    let id: String
    let agent: String
    let observedUses: Int
}

struct UsageSkillAgentSeriesViewData: Equatable {
    let skillKey: String
    let agent: String
    let observedUses: Int
}

struct UsageTimeBucketViewData: Identifiable, Equatable {
    let id: String
    let label: String
    let startAt: String
    let endAt: String
    let observedUses: Int
    let bySkill: [UsageSkillSeriesViewData]
    let byAgent: [UsageAgentSeriesViewData]
    let bySkillAgent: [UsageSkillAgentSeriesViewData]
}

struct UsageHourlyActivityViewData: Equatable {
    let weekday: Int
    let hour: Int
    let observedUses: Int
}

struct UsageHourlyActivityGrid: Equatable {
    private static let weekdayCount = 7
    private static let hourCount = 24

    private let slots: [Int]
    let maximum: Int

    init(_ activity: [UsageHourlyActivityViewData]) {
        var slots = Array(repeating: 0, count: Self.weekdayCount * Self.hourCount)
        for item in activity where (0..<Self.weekdayCount).contains(item.weekday) && (0..<Self.hourCount).contains(item.hour) {
            slots[(item.weekday * Self.hourCount) + item.hour] = item.observedUses
        }
        self.slots = slots
        maximum = slots.max() ?? 0
    }

    func observedUses(weekday: Int, hour: Int) -> Int {
        guard (0..<Self.weekdayCount).contains(weekday), (0..<Self.hourCount).contains(hour) else {
            return 0
        }
        return slots[(weekday * Self.hourCount) + hour]
    }
}

struct UsageSkillAgentMatrixViewData: Equatable {
    let skillKey: String
    let skillRef: String?
    let skillLabel: String
    let agent: String
    let observedUses: Int
}

struct UsageChartSeriesViewData: Identifiable, Equatable {
    let id: String
    let label: String
    let values: [Int]
    let colorIndex: Int
    let agentIdentityTargetId: String?
}

struct UsageChartViewData: Equatable {
    let labels: [String]
    let series: [UsageChartSeriesViewData]
    let totals: [Int]
}

struct UsageRecentObservationViewData: Identifiable, Equatable {
    let id: String
    let observedAt: String
    let agent: String
    let skillLabel: String
    let projectLabel: String
    let evidenceKind: String
    let confidence: String
}

struct UsageAgentCoverageViewData: Identifiable, Equatable {
    let id: String
    let agent: String
    let status: String
    let sourceKind: String?
    let parserRevision: String?
    let observedUses: Int
    let inferredSignals: Int
    let lastScannedAt: String?
    let coverageFrom: String?
    let coverageTo: String?
    let diagnosticsCount: Int
    let sourcesFound: Int?
    let sourceFilesScanned: Int?
    let sourceBytesScanned: Int?
}

struct SourceRow: Identifiable {
    let id: String
    let displayName: String
    let locator: String
    let kind: String
    let status: String
    let lastUpdate: String
    let warningCount: Int
    let errorCount: Int
}

struct GroupCardSkill: Identifiable, Equatable {
    let id: String
    let label: String
    let description: String
    let isEnabled: Bool
    let sourceId: String?
    let sourceTitle: String?
    let highlightQuery: String?
    let privateNote: String?

    init(
        id: String,
        label: String,
        description: String,
        isEnabled: Bool,
        sourceId: String? = nil,
        sourceTitle: String? = nil,
        highlightQuery: String? = nil,
        privateNote: String? = nil
    ) {
        self.id = id
        self.label = label
        self.description = description
        self.isEnabled = isEnabled
        self.sourceId = sourceId
        self.sourceTitle = sourceTitle
        self.highlightQuery = highlightQuery
        self.privateNote = privateNote
    }
}

struct GroupCardTarget: Identifiable, Equatable {
    let id: String
    let label: String
    let shortLabel: String
    let isEnabled: Bool
    let selectionState: TargetSelectionTriState

    init(
        id: String,
        label: String,
        shortLabel: String,
        isEnabled: Bool,
        selectionState: TargetSelectionTriState? = nil
    ) {
        self.id = id
        self.label = label
        self.shortLabel = shortLabel
        self.isEnabled = isEnabled
        self.selectionState = selectionState ?? (isEnabled ? .all : .none)
    }
}

struct GroupCardStats: Equatable {
    let downloadCount: Int?
    let starCount: Int?
    let githubURL: String?
    let localPath: String?
}

struct GroupCardModel: Identifiable, Equatable {
    let id: String
    let title: String
    let showsRecentlyUpdatedIndicator: Bool
    let originalDisplayName: String?
    let byline: String?
    let headerMetaLine: String?
    let groupPath: String?
    let sourceKind: String
    let sourceLocator: String
    let isPinned: Bool
    let health: String
    let warningCount: Int
    let errorCount: Int
    let updateStatus: String?
    let skillSelection: SelectionState
    let targetSelection: SelectionState
    let stats: GroupCardStats
    let skillsLoading: Bool
    let targetsLoading: Bool
    let skills: [GroupCardSkill]
    let targets: [GroupCardTarget]
    let saveState: SaveState
    let privateNote: String?
    let resolvedAuthor: String?
    let memberSourceIds: [String]
    let localMode: String?
    let availability: String?
    let duplicateLeafs: [DuplicateLeafPayload]
    let virtualGroupMeta: VirtualGroupMeta?
    let movedOutLeafCount: Int
    let movedOutGroups: [MovedOutGroupSummary]
    let legacyFrozenCollection: Bool
    let isExternalOwnership: Bool

    var isManagedLocalSource: Bool {
        guard !isExternalOwnership else { return false }
        let normalizedKind = sourceKind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedLocalMode = localMode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalizedKind == "local" && normalizedLocalMode != "live"
    }

    func deleteConfirmationTitle(locale: Locale) -> String {
        L10n.string("group_card.delete.confirm.title", locale: locale, arguments: [title])
    }

    func deleteConfirmationMessage(locale: Locale) -> String {
        if isExternalOwnership {
            return L10n.string("group_card.delete.confirm.message.external", locale: locale)
        }
        let normalizedKind = sourceKind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedLocalMode = localMode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalizedKind == "local" {
            if normalizedLocalMode == "live" {
                return L10n.string("group_card.delete.confirm.message.local_live", locale: locale)
            }
            return L10n.string("group_card.delete.confirm.message.local_managed", locale: locale)
        }
        return L10n.string("group_card.delete.confirm.message.git", locale: locale)
    }

    init(
        id: String,
        title: String,
        showsRecentlyUpdatedIndicator: Bool = false,
        originalDisplayName: String? = nil,
        byline: String?,
        headerMetaLine: String? = nil,
        groupPath: String?,
        sourceKind: String,
        sourceLocator: String,
        isPinned: Bool,
        health: String,
        warningCount: Int,
        errorCount: Int,
        updateStatus: String? = nil,
        skillSelection: SelectionState,
        targetSelection: SelectionState,
        stats: GroupCardStats,
        skillsLoading: Bool,
        targetsLoading: Bool,
        skills: [GroupCardSkill],
        targets: [GroupCardTarget],
        saveState: SaveState,
        privateNote: String? = nil,
        resolvedAuthor: String? = nil,
        memberSourceIds: [String] = [],
        localMode: String? = nil,
        availability: String? = nil,
        duplicateLeafs: [DuplicateLeafPayload] = [],
        virtualGroupMeta: VirtualGroupMeta? = nil,
        movedOutLeafCount: Int = 0,
        movedOutGroups: [MovedOutGroupSummary] = [],
        legacyFrozenCollection: Bool = false,
        isExternalOwnership: Bool = false
    ) {
        self.id = id
        self.title = title
        self.showsRecentlyUpdatedIndicator = showsRecentlyUpdatedIndicator
        self.originalDisplayName = originalDisplayName
        self.byline = byline
        self.headerMetaLine = headerMetaLine
        self.groupPath = groupPath
        self.sourceKind = sourceKind
        self.sourceLocator = sourceLocator
        self.isPinned = isPinned
        self.health = health
        self.warningCount = warningCount
        self.errorCount = errorCount
        self.updateStatus = updateStatus
        self.skillSelection = skillSelection
        self.targetSelection = targetSelection
        self.stats = stats
        self.skillsLoading = skillsLoading
        self.targetsLoading = targetsLoading
        self.skills = skills
        self.targets = targets
        self.saveState = saveState
        self.privateNote = privateNote
        self.resolvedAuthor = resolvedAuthor
        self.memberSourceIds = memberSourceIds
        self.localMode = localMode
        self.availability = availability
        self.duplicateLeafs = duplicateLeafs
        self.virtualGroupMeta = virtualGroupMeta
        self.movedOutLeafCount = movedOutLeafCount
        self.movedOutGroups = movedOutGroups
        self.legacyFrozenCollection = legacyFrozenCollection
        self.isExternalOwnership = isExternalOwnership
    }

    var isLiveLocalSource: Bool {
        localMode?.lowercased() == "live"
    }

    var isMissingAvailability: Bool {
        availability?.lowercased() == "missing"
    }

    var isVirtualGroup: Bool {
        sourceKind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "virtual-group"
    }

    var isAuthorGroup: Bool {
        sourceKind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "author-group"
    }

    var effectiveSourceIds: [String] {
        memberSourceIds.isEmpty ? [id] : memberSourceIds
    }

    var isLegacyFrozenCollection: Bool {
        legacyFrozenCollection || sourceKind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "collection"
    }

    var canJoinVirtualGroup: Bool {
        !isVirtualGroup && !isAuthorGroup && !isLegacyFrozenCollection && !isExternalOwnership
    }

    var hasCustomDisplayName: Bool {
        Self.normalizedDisplayName(title) != Self.normalizedDisplayName(originalDisplayName ?? title)
    }

    private static func normalizedDisplayName(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum AuthorGroupingResolver {
    nonisolated private static let gitOwnerRegexes: [NSRegularExpression] = [
        #"github\.com/([^/\s]+)/"#,
        #"git@github\.com:([^/\s]+)/"#,
        #"gitlab\.com/([^/\s]+)/"#,
        #"git@gitlab\.com:([^/\s]+)/"#,
        #"bitbucket\.org/([^/\s]+)/"#,
        #"git@bitbucket\.org:([^/\s]+)/"#,
        #"clawhub/([^/\s]+)/"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    nonisolated private static let ownerTokenRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#
    )

    nonisolated static func resolveAuthor(
        sourceKind: String,
        sourceLocator: String,
        canonicalRepo: String? = nil,
        snapshotOwnerSlug: String?,
        metadataOwnerHandle: String?,
        leafAuthors: [String?]
    ) -> String? {
        let normalizedKind = sourceKind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalizedKind == "virtual-group" || normalizedKind == "collection" {
            return nil
        }

        if let slug = normalizedAuthorHandle(snapshotOwnerSlug) {
            return slug
        }
        if let owner = normalizedAuthorHandle(metadataOwnerHandle) {
            return owner
        }
        if let canonicalRepo,
           let canonicalOwner = gitOwnerHandle(from: canonicalRepo, sourceKind: "git") {
            return canonicalOwner
        }
        if let gitOwner = gitOwnerHandle(from: sourceLocator, sourceKind: normalizedKind) {
            return gitOwner
        }

        let cleanedLeafAuthors = leafAuthors
            .compactMap { normalizedAuthorHandle($0) }
        guard !cleanedLeafAuthors.isEmpty else {
            return nil
        }

        // Pick the most frequent frontmatter author (deterministic alphabetical tie-break).
        var countsByLower: [String: (display: String, count: Int)] = [:]
        for author in cleanedLeafAuthors {
            let key = author.lowercased()
            if var existing = countsByLower[key] {
                existing.count += 1
                countsByLower[key] = existing
            } else {
                countsByLower[key] = (author, 1)
            }
        }
        return countsByLower.values
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.display.localizedCaseInsensitiveCompare(rhs.display) == .orderedAscending
            }
            .first?
            .display
    }

    nonisolated static let authorGroupIdPrefix = "author-group:"

    nonisolated static func authorGroupId(for authorHandleOrKey: String) -> String {
        "\(authorGroupIdPrefix)\(normalizedAuthorKey(authorHandleOrKey))"
    }

    nonisolated static func authorKey(fromAuthorGroupId id: String) -> String? {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(authorGroupIdPrefix) else { return nil }
        let suffix = String(trimmed.dropFirst(authorGroupIdPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        return suffix.isEmpty ? nil : suffix.lowercased()
    }

    nonisolated static func normalizedAuthorKey(_ author: String) -> String {
        author.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    nonisolated static func normalizedAuthorHandle(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let cleaned = trimmed.hasPrefix("@") ? String(trimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines) : trimmed
        guard !cleaned.isEmpty else {
            return nil
        }
        return "@\(cleaned)"
    }

    nonisolated static func gitOwnerHandle(from locator: String, sourceKind: String = "git") -> String? {
        let trimmed = locator.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let nsRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        for regex in gitOwnerRegexes {
            if let match = regex.firstMatch(in: trimmed, range: nsRange),
               match.numberOfRanges > 1,
               let range = Range(match.range(at: 1), in: trimmed) {
                return normalizedAuthorHandle(String(trimmed[range]))
            }
        }

        // Support shorthand git locators such as `vintlin/vint-draw`, `vercel-labs/skills`,
        // `github:owner/repo`, or `owner/repo/subpath`, while never matching local filesystem paths.
        let normalizedKind = sourceKind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalizedKind != "local" else { return nil }

        var candidate = trimmed
        let lower = candidate.lowercased()
        if lower.hasPrefix("github:") {
            candidate = String(candidate.dropFirst("github:".count))
        } else if lower.hasPrefix("gitlab:") {
            candidate = String(candidate.dropFirst("gitlab:".count))
        } else if lower.hasPrefix("bitbucket:") {
            candidate = String(candidate.dropFirst("bitbucket:".count))
        }

        guard !candidate.hasPrefix("/"),
              !candidate.hasPrefix("~"),
              !candidate.hasPrefix("."),
              !candidate.contains("://"),
              !candidate.contains("\\"),
              !candidate.contains(" "),
              !candidate.contains(":") else {
            return nil
        }

        let parts = candidate.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return nil }
        let owner = String(parts[0])
        let repo = String(parts[1])
        guard !owner.isEmpty, !repo.isEmpty else { return nil }
        if let regex = ownerTokenRegex {
            let ownerRange = NSRange(owner.startIndex..<owner.endIndex, in: owner)
            guard regex.firstMatch(in: owner, range: ownerRange) != nil else {
                return nil
            }
        }
        return normalizedAuthorHandle(owner)
    }
}

struct HomeAuthorSection: Identifiable, Equatable {
    enum Kind: Equatable {
        case pinned
        case author(String)
        case standalone
    }

    let id: String
    let kind: Kind
    let authorHandle: String?
    let cards: [GroupCardModel]
    let isCollapsed: Bool

    var repositoryCount: Int { cards.count }
    var skillCount: Int { cards.reduce(0) { $0 + $1.skills.count } }
}

struct DetailSkill: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let summary: String
    let version: String?
    let author: String
    let originLabel: String
    let starCount: Int?
    let folderPath: String?
    let relativeFolderPath: String?
    let documents: [DocumentTab]
    let detailLines: [String]
    let documentContent: String
    let isEnabled: Bool
    let warningCount: Int
    let sourceTitle: String?
    let memberSourceId: String?

    init(
        id: String,
        title: String,
        summary: String,
        version: String?,
        author: String,
        originLabel: String,
        starCount: Int?,
        folderPath: String?,
        relativeFolderPath: String?,
        documents: [DocumentTab],
        detailLines: [String],
        documentContent: String,
        isEnabled: Bool,
        warningCount: Int,
        sourceTitle: String? = nil,
        memberSourceId: String? = nil
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.version = version
        self.author = author
        self.originLabel = originLabel
        self.starCount = starCount
        self.folderPath = folderPath
        self.relativeFolderPath = relativeFolderPath
        self.documents = documents
        self.detailLines = detailLines
        self.documentContent = documentContent
        self.isEnabled = isEnabled
        self.warningCount = warningCount
        self.sourceTitle = sourceTitle
        self.memberSourceId = memberSourceId
    }
}

struct MetadataEntry: Identifiable, Equatable, Sendable {
    let id: String
    let key: String
    let value: String
}

struct DocumentDescriptor: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let path: String
    let metadata: [MetadataEntry]
    let renderCacheKey: String
    let externalURL: String?
    let isEditable: Bool
    let readOnlyReason: String?
    let contentHash: String?

    init(
        id: String,
        title: String,
        path: String,
        metadata: [MetadataEntry],
        renderCacheKey: String,
        externalURL: String?,
        isEditable: Bool = false,
        readOnlyReason: String? = nil,
        contentHash: String? = nil
    ) {
        self.id = id
        self.title = title
        self.path = path
        self.metadata = metadata
        self.renderCacheKey = renderCacheKey
        self.externalURL = externalURL
        self.isEditable = isEditable
        self.readOnlyReason = readOnlyReason
        self.contentHash = contentHash
    }

    var placeholderTab: DocumentTab {
        DocumentTab(
            id: id,
            title: title,
            path: path,
            metadata: metadata,
            content: "",
            renderCacheKey: renderCacheKey,
            externalURL: externalURL,
            isLoaded: false,
            isEditable: isEditable,
            readOnlyReason: readOnlyReason,
            contentHash: contentHash
        )
    }
}

struct DocumentTab: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let path: String
    let metadata: [MetadataEntry]
    let content: String
    let renderCacheKey: String
    let externalURL: String?
    let isLoaded: Bool
    let isEditable: Bool
    let readOnlyReason: String?
    let contentHash: String?

    init(
        id: String,
        title: String,
        path: String,
        metadata: [MetadataEntry],
        content: String,
        renderCacheKey: String,
        externalURL: String?,
        isLoaded: Bool = true,
        isEditable: Bool = false,
        readOnlyReason: String? = nil,
        contentHash: String? = nil
    ) {
        self.id = id
        self.title = title
        self.path = path
        self.metadata = metadata
        self.content = content
        self.renderCacheKey = renderCacheKey
        self.externalURL = externalURL
        self.isLoaded = isLoaded
        self.isEditable = isEditable
        self.readOnlyReason = readOnlyReason
        self.contentHash = contentHash
    }

    var descriptor: DocumentDescriptor {
        DocumentDescriptor(
            id: id,
            title: title,
            path: path,
            metadata: metadata,
            renderCacheKey: renderCacheKey,
            externalURL: externalURL,
            isEditable: isEditable,
            readOnlyReason: readOnlyReason,
            contentHash: contentHash
        )
    }
}

struct DetailTarget: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let shortLabel: String
    let isEnabled: Bool
    let selectionState: TargetSelectionTriState

    init(
        id: String,
        label: String,
        shortLabel: String,
        isEnabled: Bool,
        selectionState: TargetSelectionTriState? = nil
    ) {
        self.id = id
        self.label = label
        self.shortLabel = shortLabel
        self.isEnabled = isEnabled
        self.selectionState = selectionState ?? (isEnabled ? .all : .none)
    }
}

struct FileTreeItem: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let path: String
    let isDirectory: Bool
    let isSkillRoot: Bool
    let isSkillDocument: Bool
    let skillId: String?
    let children: [FileTreeItem]
}

struct SnapshotTrust: Equatable, Sendable {
    let official: Bool
    let trending: Bool
    let hot: Bool
    let audited: Bool

    var labels: [String] {
        var values: [String] = []
        if official { values.append("Official") }
        if trending { values.append("Trending") }
        if hot { values.append("Hot") }
        if audited { values.append("Audited") }
        return values
    }
}

struct SnapshotOwner: Equatable, Sendable {
    let slug: String
    let sourceURL: String
    let githubURL: String?
    let sourceCount: Int?
    let skillCount: Int?
    let totalInstalls: Int?
}

struct SnapshotInstalledOn: Equatable, Sendable {
    let agent: String
    let installs: Int?
}

struct SnapshotAudits: Equatable, Sendable {
    let gen: String?
    let socket: String?
    let snyk: String?
    let riskLevel: String?
}

struct SnapshotSkill: Equatable, Sendable {
    let skillId: String
    let title: String
    let installs: Int?
    let weeklyInstalls: Int?
    let firstSeen: String?
    let summary: String
    let installedOn: [SnapshotInstalledOn]
    let audits: SnapshotAudits?
}

struct SourceSnapshotData: Equatable, Sendable {
    let canonicalRepo: String
    let title: String
    let provider: String
    let sourceURL: String
    let repoURL: String
    let repoLabel: String
    let totalInstalls: Int?
    let skillCount: Int?
    let repoStars: Int?
    let forkCount: Int?
    let description: String
    let topics: [String]
    let language: String?
    let defaultBranch: String?
    let pushedAt: String?
    let owner: SnapshotOwner
    let skills: [SnapshotSkill]
    let trust: SnapshotTrust?
}

struct ImportMatchedSkill: Equatable {
    let skillId: String
    let title: String
    let installs: Int?
}

struct DetailViewData {
    let sourceId: String
    let revision: String
    let title: String
    let originalDisplayName: String
    let subtitle: String
    let author: String
    let originLabel: String
    let starCount: Int?
    let groupStats: GroupCardStats
    let sourceDetailLines: [String]
    let sourceRepositoryURL: String?
    let locator: String
    let groupPath: String?
    let updatedAt: String
    let updatedRelative: String
    let health: String
    let warningCount: Int
    let errorCount: Int
    let enabledSkillCount: Int
    let totalSkillCount: Int
    let enabledTargetCount: Int
    let saveState: SaveState
    let skillSelection: SelectionState
    let targetSelection: SelectionState
    let enabledTargetLabels: [String]
    let sourceFacts: [String]
    let deploymentFacts: [String]
    let fileTree: [FileTreeItem]
    let groupDocuments: [DocumentTab]
    let targets: [DetailTarget]
    let skills: [DetailSkill]
    let localMode: String?
    let availability: String?
    let duplicateLeafs: [DuplicateLeafPayload]
    let sourceKind: String
    let virtualGroupSources: [VirtualGroupSourceSummary]
    let missingLeafRefs: [VirtualGroupLeafRefPayload]
    let movedOutGroups: [MovedOutGroupSummary]
    let movedOutLeafCount: Int
    let legacyFrozenCollection: Bool

    init(
        sourceId: String,
        revision: String,
        title: String,
        originalDisplayName: String? = nil,
        subtitle: String,
        author: String,
        originLabel: String,
        starCount: Int?,
        groupStats: GroupCardStats,
        sourceDetailLines: [String],
        sourceRepositoryURL: String?,
        locator: String,
        groupPath: String?,
        updatedAt: String,
        updatedRelative: String,
        health: String,
        warningCount: Int,
        errorCount: Int,
        enabledSkillCount: Int,
        totalSkillCount: Int,
        enabledTargetCount: Int,
        saveState: SaveState,
        skillSelection: SelectionState,
        targetSelection: SelectionState,
        enabledTargetLabels: [String],
        sourceFacts: [String],
        deploymentFacts: [String],
        fileTree: [FileTreeItem],
        groupDocuments: [DocumentTab],
        targets: [DetailTarget],
        skills: [DetailSkill],
        localMode: String? = nil,
        availability: String? = nil,
        duplicateLeafs: [DuplicateLeafPayload] = [],
        sourceKind: String = "unknown",
        virtualGroupSources: [VirtualGroupSourceSummary] = [],
        missingLeafRefs: [VirtualGroupLeafRefPayload] = [],
        movedOutGroups: [MovedOutGroupSummary] = [],
        movedOutLeafCount: Int = 0,
        legacyFrozenCollection: Bool = false
    ) {
        self.sourceId = sourceId
        self.revision = revision
        self.title = title
        self.originalDisplayName = originalDisplayName ?? title
        self.subtitle = subtitle
        self.author = author
        self.originLabel = originLabel
        self.starCount = starCount
        self.groupStats = groupStats
        self.sourceDetailLines = sourceDetailLines
        self.sourceRepositoryURL = sourceRepositoryURL
        self.locator = locator
        self.groupPath = groupPath
        self.updatedAt = updatedAt
        self.updatedRelative = updatedRelative
        self.health = health
        self.warningCount = warningCount
        self.errorCount = errorCount
        self.enabledSkillCount = enabledSkillCount
        self.totalSkillCount = totalSkillCount
        self.enabledTargetCount = enabledTargetCount
        self.saveState = saveState
        self.skillSelection = skillSelection
        self.targetSelection = targetSelection
        self.enabledTargetLabels = enabledTargetLabels
        self.sourceFacts = sourceFacts
        self.deploymentFacts = deploymentFacts
        self.fileTree = fileTree
        self.groupDocuments = groupDocuments
        self.targets = targets
        self.skills = skills
        self.localMode = localMode
        self.availability = availability
        self.duplicateLeafs = duplicateLeafs
        self.sourceKind = sourceKind
        self.virtualGroupSources = virtualGroupSources
        self.missingLeafRefs = missingLeafRefs
        self.movedOutGroups = movedOutGroups
        self.movedOutLeafCount = movedOutLeafCount
        self.legacyFrozenCollection = legacyFrozenCollection
    }

    var hasCustomDisplayName: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
            != originalDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum ImportLoadPhase: Equatable {
    case idle
    case loading
    case ready
    case failed(PresentationText)
}

enum ImportPageMode: String, Equatable {
    case recommended
    case localScan
}

enum ImportLocalSubMode: String, CaseIterable, Identifiable, Equatable, Sendable {
    case importFolder
    case agentScan

    var id: String { rawValue }
}

enum LocalImportMode: String, CaseIterable, Identifiable, Equatable, Sendable {
    case live
    case copy

    var id: String { rawValue }

    static func recommended(for path: String, homeDirectory: String = NSHomeDirectory()) -> LocalImportMode {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .live }

        let strippedFileScheme: String
        if trimmed.hasPrefix("file://"), let url = URL(string: trimmed) {
            strippedFileScheme = url.path
        } else {
            strippedFileScheme = trimmed
        }

        let normalizedHome = URL(fileURLWithPath: homeDirectory, isDirectory: true).standardizedFileURL.path
        let expanded: String
        if strippedFileScheme == "~" {
            expanded = normalizedHome
        } else if strippedFileScheme.hasPrefix("~/") {
            expanded = normalizedHome + "/" + strippedFileScheme.dropFirst(2)
        } else {
            expanded = strippedFileScheme
        }
        let standardized = URL(fileURLWithPath: expanded).standardizedFileURL.path
        let downloadsPath = URL(fileURLWithPath: normalizedHome, isDirectory: true)
            .appendingPathComponent("Downloads", isDirectory: true)
            .standardizedFileURL.path

        let copyRoots = [
            downloadsPath,
            "/tmp",
            "/private/tmp",
            "/var/folders",
            "/private/var/folders",
            "/Volumes",
        ]

        for root in copyRoots {
            if standardized == root || standardized.hasPrefix(root + "/") {
                return .copy
            }
        }
        return .live
    }
}

enum LocalScanTakeoverMode: String, CaseIterable, Identifiable, Equatable, Sendable {
    case absorb
    case gitRepository
    case observe

    var id: String { rawValue }

    nonisolated static func resolvableGitLocator(from provenance: LocalScanProvenancePayload?) -> String? {
        guard let provenance else { return nil }
        let candidates = [provenance.upstreamLocator, provenance.remoteUrl]
        for raw in candidates {
            guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
                continue
            }
            let lower = trimmed.lowercased()
            if lower.hasPrefix("clawhub:") || trimmed.hasPrefix("/") || trimmed.hasPrefix("./") || trimmed.hasPrefix("../") || trimmed.hasPrefix("~") {
                continue
            }
            if lower.contains("github.com/") || lower.contains("gitlab.com/") || lower.contains("bitbucket.org/")
                || lower.hasPrefix("git@") || AuthorGroupingResolver.gitOwnerHandle(from: trimmed, sourceKind: "git") != nil {
                return trimmed
            }
        }
        return nil
    }
}

enum DetailSkillFilterMode: String, CaseIterable, Identifiable, Equatable, Sendable {
    case all
    case enabled
    case disabled

    var id: String { rawValue }
}

struct DetailSkillListFilter: Equatable, Sendable {
    struct Counts: Equatable, Sendable {
        let all: Int
        let enabled: Int
        let disabled: Int
    }

    var query: String = ""
    var mode: DetailSkillFilterMode = .all

    func counts(for skills: [DetailSkill]) -> Counts {
        let enabledCount = skills.reduce(into: 0) { count, skill in
            if skill.isEnabled { count += 1 }
        }
        return Counts(
            all: skills.count,
            enabled: enabledCount,
            disabled: skills.count - enabledCount
        )
    }

    func filteredSkills(from skills: [DetailSkill]) -> [DetailSkill] {
        let normalizedQuery = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)

        return skills.filter { skill in
            switch mode {
            case .all:
                break
            case .enabled:
                guard skill.isEnabled else { return false }
            case .disabled:
                guard !skill.isEnabled else { return false }
            }

            guard !normalizedQuery.isEmpty else { return true }
            let haystack = [skill.title, skill.id, skill.summary]
            return haystack.contains { field in
                field.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                    .contains(normalizedQuery)
            }
        }
    }
}

struct ImportGroupSkill: Identifiable, Equatable {
    let matchedSourceId: String?
    let matchKind: String?
    let id: String
    let title: String
    let summary: String
    let selectedByDefault: Bool
    let selection: ImportSkillSelection
    let selectorAliases: [String]

    init(
        id: String,
        title: String,
        summary: String,
        selectedByDefault: Bool,
        selection: ImportSkillSelection? = nil,
        selectorAliases: [String] = [],
        matchedSourceId: String? = nil,
        matchKind: String? = nil
    ) {
        self.matchedSourceId = matchedSourceId
        self.matchKind = matchKind
        self.id = id
        self.title = title
        self.summary = summary
        self.selectedByDefault = selectedByDefault
        self.selection = selection ?? .repoPath(id)
        self.selectorAliases = selectorAliases
    }
}

struct ImportGroupTarget: Identifiable, Equatable {
    let id: String
    let selectedByDefault: Bool
}

struct LocalImportChoice: Identifiable, Equatable {
    let id: String
    let label: String
    let locator: String
    let selectedSkills: [ImportSkillSelection]
    let candidateId: String?
    let contentHash: String?
    let matchedSourceId: String?
    let matchKind: String?
    let securityScan: SecurityScanSummaryViewData?

    init(
        id: String,
        label: String,
        locator: String,
        selectedSkills: [ImportSkillSelection],
        candidateId: String? = nil,
        contentHash: String? = nil,
        matchedSourceId: String? = nil,
        matchKind: String? = nil,
        securityScan: SecurityScanSummaryViewData? = nil
    ) {
        self.id = id
        self.label = label
        self.locator = locator
        self.selectedSkills = selectedSkills
        self.candidateId = candidateId
        self.contentHash = contentHash
        self.matchedSourceId = matchedSourceId
        self.matchKind = matchKind
        self.securityScan = securityScan
    }
}

struct LocalScanOccurrencePayload: Identifiable, Equatable, Sendable {
    var id: String { occurrenceId }
    let occurrenceId: String
    let entryPath: String
    let realPath: String
    let entryKind: String
    let linkText: String?
    let contentHash: String
    let rootPath: String
    let rootKind: String
    let readerTargetIds: [String]
    let fingerprint: String
}

struct ResolveLocalScanGroupSelectionPayload: Equatable, Sendable {
    let skillId: String
    let variantId: String
    let candidateId: String?
    let occurrenceIds: [String]
    let expectedContentHash: String
    let deployTargetIds: [String]
    let matchedSourceId: String?
    let matchedLeafId: String?
    let matchKind: String?
    let driftDecision: String?
}

struct ResolveLocalScanGroupRequest: Equatable, Sendable {
    let operationId: String
    let scanRevision: String?
    let groupId: String
    let action: String
    let commitStrategy: String?
    let displayName: String?
    let autoTag: String?
    let gitUpstreamLocator: String?
    let selections: [ResolveLocalScanGroupSelectionPayload]
    let acknowledgedSecurityDigest: String?
    let allowDriftCleanup: Bool?
}

struct LocalImportDetectedSkill: Identifiable, Equatable {
    let id: String
    let title: String
    let localPath: String
    let discoveredTargets: [String]
    let validationStatus: String
    let skillId: String?
    let variantId: String?
    let candidateId: String?
    let contentHash: String?
    let matchedSourceId: String?
    let matchedLeafId: String?
    let matchKind: String?
    let securityScan: SecurityScanSummaryViewData?
    let importable: Bool
    let selectedByDefault: Bool
    let occurrences: [LocalScanOccurrencePayload]

    var entryPaths: [String] {
        if !occurrences.isEmpty {
            return occurrences.map(\.entryPath)
        }
        return [localPath]
    }

    init(
        id: String,
        title: String,
        localPath: String,
        discoveredTargets: [String],
        validationStatus: String,
        skillId: String? = nil,
        variantId: String? = nil,
        candidateId: String? = nil,
        contentHash: String? = nil,
        matchedSourceId: String? = nil,
        matchedLeafId: String? = nil,
        matchKind: String? = nil,
        securityScan: SecurityScanSummaryViewData? = nil,
        importable: Bool = true,
        selectedByDefault: Bool = true,
        occurrences: [LocalScanOccurrencePayload] = []
    ) {
        self.id = id
        self.title = title
        self.localPath = localPath
        self.discoveredTargets = discoveredTargets
        self.validationStatus = validationStatus
        self.skillId = skillId
        self.variantId = variantId
        self.candidateId = candidateId
        self.contentHash = contentHash
        self.matchedSourceId = matchedSourceId
        self.matchedLeafId = matchedLeafId
        self.matchKind = matchKind
        self.securityScan = securityScan
        self.importable = importable
        self.selectedByDefault = selectedByDefault
        self.occurrences = occurrences
    }
}

struct LocalImportInfo: Equatable {
    let validationStatus: String
    let selectedChoiceId: String?
    let choices: [LocalImportChoice]
    let detectedSkills: [LocalImportDetectedSkill]
    var provenance: LocalScanProvenancePayload? = nil
    var commitStrategy: String? = nil
    var autoTag: String? = nil
    var scanRevision: String? = nil
    var securityDigest: String? = nil
}

struct ImportGroupItem: Identifiable, Equatable {
    let sourceMetadata: SourceSummaryPayload?
    var localMode: String? { sourceMetadata?.localMode }
    var availability: String? { sourceMetadata?.availability }
    var duplicateLeafs: [DuplicateLeafPayload]? { sourceMetadata?.duplicateLeafs }
    let id: String
    let title: String
    let locator: String
    let canonicalRepo: String
    let preparationId: String?
    let preparationStatus: String?
    let securityScan: SecurityScanSummaryViewData?
    let preparedAt: String?
    let expiresAt: String?
    let isInstalledLocally: Bool
    let aliases: [String]
    let summary: String
    let starCount: Int?
    let totalInstalls: Int?
    let skillCount: Int?
    let matchedSkillNames: [String]
    let matchedSkills: [ImportMatchedSkill]
    let provider: String
    let localImport: LocalImportInfo?
    let snapshot: SourceSnapshotData?
    let enrichPhase: ImportLoadPhase
    let previewPhase: ImportLoadPhase
    let skills: [ImportGroupSkill]
    let targets: [ImportGroupTarget]

    init(
        id: String,
        title: String,
        locator: String,
        canonicalRepo: String,
        preparationId: String? = nil,
        preparationStatus: String? = nil,
        securityScan: SecurityScanSummaryViewData? = nil,
        preparedAt: String? = nil,
        expiresAt: String? = nil,
        isInstalledLocally: Bool,
        aliases: [String],
        summary: String,
        starCount: Int?,
        totalInstalls: Int?,
        skillCount: Int?,
        matchedSkillNames: [String],
        matchedSkills: [ImportMatchedSkill],
        provider: String,
        localImport: LocalImportInfo?,
        snapshot: SourceSnapshotData?,
        enrichPhase: ImportLoadPhase,
        previewPhase: ImportLoadPhase,
        skills: [ImportGroupSkill],
        targets: [ImportGroupTarget],
        sourceMetadata: SourceSummaryPayload? = nil
    ) {
        self.sourceMetadata = sourceMetadata
        self.id = id
        self.title = title
        self.locator = locator
        self.canonicalRepo = canonicalRepo
        self.preparationId = preparationId
        self.preparationStatus = preparationStatus
        self.securityScan = securityScan
        self.preparedAt = preparedAt
        self.expiresAt = expiresAt
        self.isInstalledLocally = isInstalledLocally
        self.aliases = aliases
        self.summary = summary
        self.starCount = starCount
        self.totalInstalls = totalInstalls
        self.skillCount = skillCount
        self.matchedSkillNames = matchedSkillNames
        self.matchedSkills = matchedSkills
        self.provider = provider
        self.localImport = localImport
        self.snapshot = snapshot
        self.enrichPhase = enrichPhase
        self.previewPhase = previewPhase
        self.skills = skills
        self.targets = targets
    }
}

struct DeploymentRow: Identifiable {
    let id: String
    let kind: String
    let skill: String
    let target: String
    let path: String
    let result: String
}

struct DeploymentSummary {
    let create: Int
    let update: Int
    let remove: Int
    let blocked: Int
    let noop: Int

    static let empty = DeploymentSummary(create: 0, update: 0, remove: 0, blocked: 0, noop: 0)
}

struct DoctorIssueRow: Identifiable {
    let id: String
    let severity: String
    let code: String
    let message: String
    let sourceId: String
    let target: String
}

struct PendingDetailRename: Equatable {
    let sourceId: String
    let title: String
    let originalDisplayName: String
}
