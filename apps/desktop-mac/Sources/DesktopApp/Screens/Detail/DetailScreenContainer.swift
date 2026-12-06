import Foundation

@MainActor
@Observable
final class DetailScreenState {
    var detailSkillIdByGroup: [String: String] = [:]
    var detailShowsGroupOverviewByGroup: [String: Bool] = [:]
    var detailHoveredItemIdByGroup: [String: String] = [:]
    var detailSelectedTreeItemIdByGroup: [String: String] = [:]
    var detailCollapsedTreeItemIdsByGroup: [String: [String]] = [:]
    var detailDocumentTabIdByGroup: [String: String] = [:]
    var detailDocumentTabIdBySkill: [String: String] = [:]
    var pendingDetailSkillIdByGroup: [String: String] = [:]
    var pendingDetailDocumentIdByGroup: [String: String] = [:]
    var pendingDetailDocumentIdBySkill: [String: String] = [:]
    var detailSkillSelectionTokenByGroup: [String: UInt64] = [:]
    var detailDocumentSelectionTokenByGroup: [String: UInt64] = [:]
    var detailDocumentSelectionTokenBySkill: [String: UInt64] = [:]
    var detailDocumentLoadRevision: UInt64 = 0
    var securityScanStateByLeafId: [String: SecurityScanViewState] = [:]
}

@MainActor
final class DetailScreenContainer {
    private let state: DesktopAppState
    private let groupTagController: GroupTagController
    private let detailSnapshot: (String) -> DetailViewModel.Snapshot?
    private let groupDocumentProvider: (String, String) async -> DocumentTab?
    private let fallbackRowProvider: (String) -> SourceRow?
    private let toastPresenter: (ToastStyle, String) -> Void
    private let shouldInspectDetailProvider: (String) -> Bool
    private let isUpdatingCurrentGroupProvider: () -> Bool
    private let selectSourceAction: (String) async -> Void
    private let updateCurrentGroupAction: () async -> Void
    private let toggleAllSkillsAction: (String) async -> Void
    private let setSkillEnabledAction: (String, Bool, String) async -> Void
    private let toggleAllTargetsAction: (String) async -> Void
    private let setTargetEnabledAction: (String, Bool, Bool, String) async -> Void
    private let retryConfigurationAction: (String) -> Void
    private let securityScanProvider: (String, String, Bool) async -> SecurityScanViewState
    private var cachedDetailSourceId: String?
    private var cachedDetailRevision: String?
    var onRenameGroup: ((String, String, String) -> Void)?
    private var cachedDetailViewModel: DetailViewModel?
    private var cachedDocumentsByRenderCacheKey: [String: DocumentTab] = [:]
    private var documentTasksByRenderCacheKey: [String: Task<DocumentTab?, Never>] = [:]
    let screenState = DetailScreenState()

    private static func defaultGroupTagController(state: DesktopAppState) -> GroupTagController {
        GroupTagController(
            state: state,
            store: DesktopGroupTagStore(),
            recommendationsProvider: { [] },
            sourceCanonicalRepo: { _ in nil },
            sourceLocator: { _ in nil },
            randomAccent: { .blue }
        )
    }

    init(
        state: DesktopAppState,
        groupTagController: GroupTagController,
        detailSnapshot: @escaping (String) -> DetailViewModel.Snapshot?,
        groupDocument: @escaping (String, String) async -> DocumentTab? = { _, _ in nil },
        fallbackRow: @escaping (String) -> SourceRow? = { _ in nil },
        toastPresenter: @escaping (ToastStyle, String) -> Void = { _, _ in },
        shouldInspectDetail: @escaping (String) -> Bool = { _ in false },
        isUpdatingCurrentGroup: @escaping () -> Bool = { false },
        selectSource: @escaping (String) async -> Void = { _ in },
        updateCurrentGroup: @escaping () async -> Void = {},
        toggleAllSkills: @escaping (String) async -> Void = { _ in },
        setSkillEnabled: @escaping (String, Bool, String) async -> Void = { _, _, _ in },
        toggleAllTargets: @escaping (String) async -> Void = { _ in },
        setTargetEnabled: @escaping (String, Bool, Bool, String) async -> Void = { _, _, _, _ in },
        retryConfiguration: @escaping (String) -> Void = { _ in },
        securityScanProvider: @escaping (String, String, Bool) async -> SecurityScanViewState = { _, _, _ in .unavailable },
        onRenameGroup: ((String, String, String) -> Void)? = nil
    ) {
        self.state = state
        self.groupTagController = groupTagController
        self.detailSnapshot = detailSnapshot
        self.groupDocumentProvider = groupDocument
        self.fallbackRowProvider = fallbackRow
        self.toastPresenter = toastPresenter
        self.shouldInspectDetailProvider = shouldInspectDetail
        self.isUpdatingCurrentGroupProvider = isUpdatingCurrentGroup
        self.selectSourceAction = selectSource
        self.updateCurrentGroupAction = updateCurrentGroup
        self.toggleAllSkillsAction = toggleAllSkills
        self.setSkillEnabledAction = setSkillEnabled
        self.toggleAllTargetsAction = toggleAllTargets
        self.setTargetEnabledAction = setTargetEnabled
        self.retryConfigurationAction = retryConfiguration
        self.securityScanProvider = securityScanProvider
        self.onRenameGroup = onRenameGroup
    }

    convenience init(
        state: DesktopAppState,
        detailSnapshot: @escaping (String) -> DetailViewModel.Snapshot?,
        groupDocument: @escaping (String, String) async -> DocumentTab? = { _, _ in nil },
        fallbackRow: @escaping (String) -> SourceRow? = { _ in nil },
        toastPresenter: @escaping (ToastStyle, String) -> Void = { _, _ in },
        shouldInspectDetail: @escaping (String) -> Bool = { _ in false },
        isUpdatingCurrentGroup: @escaping () -> Bool = { false },
        selectSource: @escaping (String) async -> Void = { _ in },
        updateCurrentGroup: @escaping () async -> Void = {},
        toggleAllSkills: @escaping (String) async -> Void = { _ in },
        setSkillEnabled: @escaping (String, Bool, String) async -> Void = { _, _, _ in },
        toggleAllTargets: @escaping (String) async -> Void = { _ in },
        setTargetEnabled: @escaping (String, Bool, Bool, String) async -> Void = { _, _, _, _ in },
        retryConfiguration: @escaping (String) -> Void = { _ in },
        securityScanProvider: @escaping (String, String, Bool) async -> SecurityScanViewState = { _, _, _ in .unavailable },
        onRenameGroup: ((String, String, String) -> Void)? = nil
    ) {
        self.init(
            state: state,
            groupTagController: Self.defaultGroupTagController(state: state),
            detailSnapshot: detailSnapshot,
            groupDocument: groupDocument,
            fallbackRow: fallbackRow,
            toastPresenter: toastPresenter,
            shouldInspectDetail: shouldInspectDetail,
            isUpdatingCurrentGroup: isUpdatingCurrentGroup,
            selectSource: selectSource,
            updateCurrentGroup: updateCurrentGroup,
            toggleAllSkills: toggleAllSkills,
            setSkillEnabled: setSkillEnabled,
            toggleAllTargets: toggleAllTargets,
            setTargetEnabled: setTargetEnabled,
            retryConfiguration: retryConfiguration,
            securityScanProvider: securityScanProvider
        )
    }

    var sourceId: String? {
        guard case .detail(let sourceId) = state.view.currentRoute else {
            return nil
        }
        return sourceId
    }

    func securityScanState(for leafId: String) -> SecurityScanViewState {
        screenState.securityScanStateByLeafId[leafId] ?? .unavailable
    }

    func inspectSkillSecurity(sourceId: String, leafId: String, refresh: Bool = false) async {
        screenState.securityScanStateByLeafId[leafId] = .loading
        screenState.securityScanStateByLeafId[leafId] = await securityScanProvider(sourceId, leafId, refresh)
    }

    func retrySkillSecurity(sourceId: String, leafId: String) async {
        await inspectSkillSecurity(sourceId: sourceId, leafId: leafId, refresh: true)
    }

    var fallbackRow: SourceRow? {
        guard let sourceId else {
            return nil
        }
        return fallbackRowProvider(sourceId)
    }

    var isUpdatingCurrentGroup: Bool {
        isUpdatingCurrentGroupProvider()
    }

    var detailRevision: String? {
        guard let sourceId else { return nil }
        return detailSnapshot(sourceId)?.revision
    }

    var viewModel: DetailViewModel? {
        guard let sourceId,
              let snapshot = detailSnapshot(sourceId) else {
            return nil
        }

        if cachedDetailSourceId == sourceId,
           cachedDetailRevision == snapshot.revision,
           let cachedDetailViewModel {
            return cachedDetailViewModel
        }

        if cachedDetailSourceId != sourceId || cachedDetailRevision != snapshot.revision {
            documentTasksByRenderCacheKey.values.forEach { $0.cancel() }
            documentTasksByRenderCacheKey.removeAll()
            cachedDocumentsByRenderCacheKey.removeAll()
        }

        let nextViewModel = DetailViewModel(snapshot: snapshot)
        cachedDetailSourceId = sourceId
        cachedDetailRevision = snapshot.revision
        cachedDetailViewModel = nextViewModel
        return nextViewModel
    }

    func groupDocument(
        sourceId: String,
        documentId: String,
        renderCacheKey: String
    ) -> DocumentTab? {
        guard !sourceId.isEmpty, !documentId.isEmpty, !renderCacheKey.isEmpty else {
            return nil
        }
        return cachedDocumentsByRenderCacheKey[renderCacheKey]
    }

    func loadDocument(
        sourceId: String,
        documentId: String,
        renderCacheKey: String
    ) async {
        guard !sourceId.isEmpty, !documentId.isEmpty, !renderCacheKey.isEmpty else {
            return
        }
        if cachedDocumentsByRenderCacheKey[renderCacheKey] != nil {
            return
        }
        if let task = documentTasksByRenderCacheKey[renderCacheKey] {
            _ = await task.value
            return
        }

        let task = Task { [groupDocumentProvider] in
            await groupDocumentProvider(sourceId, documentId)
        }
        documentTasksByRenderCacheKey[renderCacheKey] = task
        let document = await task.value
        if let document {
            cachedDocumentsByRenderCacheKey[renderCacheKey] = document
            screenState.detailDocumentLoadRevision &+= 1
        }
        documentTasksByRenderCacheKey[renderCacheKey] = nil
    }

    func groupTags(for sourceId: String, locale: Locale) -> [GroupTagDisplayItem] {
        groupTagController.resolvedTags(forSourceId: sourceId, locale: locale)
    }

    func tagSuggestions(for sourceId: String, locale: Locale) -> [GroupTagDisplayItem] {
        groupTagController.tagSuggestions(
            sourceIds: state.workspace.sourceIds,
            excluding: sourceId,
            locale: locale
        )
    }

    func canAddTag(for sourceId: String, locale: Locale) -> Bool {
        groupTagController.canAddTag(forSourceId: sourceId, locale: locale)
    }

    func hasTags(for sourceId: String, locale: Locale) -> Bool {
        groupTagController.hasTags(forSourceId: sourceId, locale: locale)
    }

    func addCustomTag(_ title: String, accent: DesktopAccentColor?, toSourceId sourceId: String, locale: Locale) -> GroupTagMutationResult {
        let result = groupTagController.addCustomTag(title, accent: accent, toSourceId: sourceId, locale: locale)
        if let message = result.toastMessage(locale: locale) {
            toastPresenter(.neutral, message)
        }
        return result
    }

    func removeCustomTag(_ tagID: String, fromSourceId sourceId: String, locale: Locale) {
        let result = groupTagController.removeCustomTag(tagID, fromSourceId: sourceId, locale: locale)
        if let message = result.toastMessage(locale: locale) {
            toastPresenter(.neutral, message)
        }
    }

    func selectSource(_ sourceId: String) async {
        await selectSourceAction(sourceId)
    }

    func enterDetail(sourceId: String) async {
        guard self.sourceId == sourceId else { return }
        reconcileDetailSelection(sourceId: sourceId)
        guard shouldInspectDetailProvider(sourceId) else { return }
        await selectSourceAction(sourceId)
        guard self.sourceId == sourceId else { return }
        reconcileDetailSelection(sourceId: sourceId)
    }

    func reconcileDetailSelection(sourceId: String) {
        guard self.sourceId == sourceId else { return }
        DetailRouteBootstrap.applySelections(state: screenState, sourceId: sourceId, detail: viewModel)
    }

    func updateCurrentGroup() async {
        await updateCurrentGroupAction()
    }

    func toggleAllSkills(sourceId: String) async {
        await toggleAllSkillsAction(sourceId)
    }

    func setSkillEnabled(_ skillId: String, enabled: Bool, sourceId: String) async {
        await setSkillEnabledAction(skillId, enabled, sourceId)
    }

    func toggleAllTargets(sourceId: String) async {
        await toggleAllTargetsAction(sourceId)
    }

    func retryConfiguration(sourceId: String) {
        retryConfigurationAction(sourceId)
    }

    func setTargetEnabled(
        _ targetId: String,
        enabled: Bool,
        expectedCurrentEnabled: Bool,
        sourceId: String
    ) async {
        await setTargetEnabledAction(targetId, enabled, expectedCurrentEnabled, sourceId)
    }
}
