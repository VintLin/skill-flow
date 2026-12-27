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
    var privateNoteRevision: UInt64 = 0
    var securityScanStateByLeafId: [String: SecurityScanViewState] = [:]
    var editingDocumentId: String?
    var editingDocumentOriginalContent = ""
    var editingDocumentDraft = ""
    var editingDocumentOpenedHash: String?
    var editingDocumentError: String?
    var isSavingDocument = false
    var isUnsavedLeaveConfirmPresented = false
    var skillSearchQueryByGroup: [String: String] = [:]
    var skillFilterModeByGroup: [String: DetailSkillFilterMode] = [:]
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
    private let setSkillsEnabledAction: ([String], Bool, String) async -> Void
    private let toggleAllTargetsAction: (String) async -> Void
    private let setTargetEnabledAction: (String, Bool, Bool, String) async -> Void
    private let retryConfigurationAction: (String) -> Void
    private let securityScanProvider: (String, String, Bool) async -> SecurityScanViewState
    private let saveSkillDocumentAction: (String, String, String, String, String) async throws -> BridgeResponse
    private let onPrivateNoteChanged: () -> Void
    private let workspaceMemoryStore = DesktopWorkspaceMemoryStore.makeShared()
    private var cachedDetailSourceId: String?
    private var cachedDetailRevision: String?
    var onRenameGroup: ((String, String, String) -> Void)?
    var onEditVirtualGroupMembers: ((String) -> Void)?
    var onUpdateLinkedSource: ((String) async -> Void)?
    var onRelocateLinkedSource: ((String, String) async -> Void)?
    var onDeleteLinkedSource: ((String) async -> Void)?
    var onOpenGroupDetail: ((String) -> Void)?
    var onUpgradeLegacyCollection: ((String) -> Void)?
    private var cachedDetailViewModel: DetailViewModel?
    private var cachedPrivateNotesRevision: UInt64?
    private var cachedPrivateNotes: [String: PrivateNote] = [:]
    private var cachedDocumentsByRenderCacheKey: [String: DocumentTab] = [:]
    private var documentTasksByRenderCacheKey: [String: Task<DocumentTab?, Never>] = [:]
    private var securityScanTokensByLeafId: [String: UInt64] = [:]
    private var securityScanTokenSeed: UInt64 = 0
    private var pendingUnsavedLeaveAction: (() -> Void)?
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
        setSkillsEnabled: (([String], Bool, String) async -> Void)? = nil,
        toggleAllTargets: @escaping (String) async -> Void = { _ in },
        setTargetEnabled: @escaping (String, Bool, Bool, String) async -> Void = { _, _, _, _ in },
        retryConfiguration: @escaping (String) -> Void = { _ in },
        securityScanProvider: @escaping (String, String, Bool) async -> SecurityScanViewState = { _, _, _ in .unavailable },
        saveSkillDocument: @escaping (String, String, String, String, String) async throws -> BridgeResponse = { _, _, _, _, _ in throw BridgeClientError.invalidResponse },
        onPrivateNoteChanged: @escaping () -> Void = {},
        onRenameGroup: ((String, String, String) -> Void)? = nil,
        onEditVirtualGroupMembers: ((String) -> Void)? = nil,
        onUpdateLinkedSource: ((String) async -> Void)? = nil,
        onRelocateLinkedSource: ((String, String) async -> Void)? = nil,
        onDeleteLinkedSource: ((String) async -> Void)? = nil,
        onOpenGroupDetail: ((String) -> Void)? = nil,
        onUpgradeLegacyCollection: ((String) -> Void)? = nil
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
        self.setSkillsEnabledAction = setSkillsEnabled ?? { skillIds, enabled, sourceId in
            for skillId in skillIds {
                await setSkillEnabled(skillId, enabled, sourceId)
            }
        }
        self.toggleAllTargetsAction = toggleAllTargets
        self.setTargetEnabledAction = setTargetEnabled
        self.retryConfigurationAction = retryConfiguration
        self.securityScanProvider = securityScanProvider
        self.saveSkillDocumentAction = saveSkillDocument
        self.onPrivateNoteChanged = onPrivateNoteChanged
        self.onRenameGroup = onRenameGroup
        self.onEditVirtualGroupMembers = onEditVirtualGroupMembers
        self.onUpdateLinkedSource = onUpdateLinkedSource
        self.onRelocateLinkedSource = onRelocateLinkedSource
        self.onDeleteLinkedSource = onDeleteLinkedSource
        self.onOpenGroupDetail = onOpenGroupDetail
        self.onUpgradeLegacyCollection = onUpgradeLegacyCollection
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
        setSkillsEnabled: (([String], Bool, String) async -> Void)? = nil,
        toggleAllTargets: @escaping (String) async -> Void = { _ in },
        setTargetEnabled: @escaping (String, Bool, Bool, String) async -> Void = { _, _, _, _ in },
        retryConfiguration: @escaping (String) -> Void = { _ in },
        securityScanProvider: @escaping (String, String, Bool) async -> SecurityScanViewState = { _, _, _ in .unavailable },
        saveSkillDocument: @escaping (String, String, String, String, String) async throws -> BridgeResponse = { _, _, _, _, _ in throw BridgeClientError.invalidResponse },
        onPrivateNoteChanged: @escaping () -> Void = {},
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
            setSkillsEnabled: setSkillsEnabled,
            toggleAllTargets: toggleAllTargets,
            setTargetEnabled: setTargetEnabled,
            retryConfiguration: retryConfiguration,
            securityScanProvider: securityScanProvider,
            saveSkillDocument: saveSkillDocument,
            onPrivateNoteChanged: onPrivateNoteChanged,
            onRenameGroup: onRenameGroup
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
        securityScanTokenSeed &+= 1
        let token = securityScanTokenSeed
        securityScanTokensByLeafId[leafId] = token
        screenState.securityScanStateByLeafId[leafId] = .loading
        let result = await securityScanProvider(sourceId, leafId, refresh)
        guard securityScanTokensByLeafId[leafId] == token else { return }
        screenState.securityScanStateByLeafId[leafId] = result
    }

    func inspectGroupSecurity(sourceId: String, leafIds: [String]) async {
        for leafId in leafIds {
            if case .loaded = screenState.securityScanStateByLeafId[leafId] {
                continue
            }
            if case .loading = screenState.securityScanStateByLeafId[leafId] {
                continue
            }
            await inspectSkillSecurity(sourceId: sourceId, leafId: leafId, refresh: false)
        }
    }

    func retrySkillSecurity(sourceId: String, leafId: String) async {
        await inspectSkillSecurity(sourceId: sourceId, leafId: leafId, refresh: true)
    }

    var hasUnsavedEditingChanges: Bool {
        screenState.editingDocumentId != nil
            && screenState.editingDocumentDraft != screenState.editingDocumentOriginalContent
    }

    func requestLeaveWithUnsavedChanges(_ action: @escaping () -> Void) {
        guard hasUnsavedEditingChanges else {
            discardEditing()
            action()
            return
        }
        pendingUnsavedLeaveAction = action
        screenState.isUnsavedLeaveConfirmPresented = true
    }

    func confirmDiscardAndLeave() {
        let action = pendingUnsavedLeaveAction
        pendingUnsavedLeaveAction = nil
        screenState.isUnsavedLeaveConfirmPresented = false
        discardEditing()
        action?()
    }

    func cancelUnsavedLeave() {
        pendingUnsavedLeaveAction = nil
        screenState.isUnsavedLeaveConfirmPresented = false
    }

    func privateNote(sourceId: String, leafId: String? = nil) -> String {
        let revision = screenState.privateNoteRevision
        if cachedPrivateNotesRevision != revision {
            cachedPrivateNotes = workspaceMemoryStore.privateNotes
            cachedPrivateNotesRevision = revision
        }
        let key = leafId.map { "skill:\(sourceId)\u{0}\($0)" } ?? "source:\(sourceId)"
        return cachedPrivateNotes[key]?.text ?? ""
    }

    @discardableResult
    func savePrivateNote(_ text: String, sourceId: String, leafId: String? = nil) -> Bool {
        let key = leafId.map { "skill:\(sourceId)\u{0}\($0)" } ?? "source:\(sourceId)"
        let saved = workspaceMemoryStore.savePrivateNote(text, for: key)
        if saved {
            screenState.privateNoteRevision &+= 1
            onPrivateNoteChanged()
        } else {
            toastPresenter(.error, L10n.string("toast.save.failed", locale: .current, arguments: [""]))
        }
        return saved
    }

    func beginEditing(_ document: DocumentTab) {
        guard document.isEditable, document.title == "SKILL.md", document.isLoaded else { return }
        screenState.editingDocumentId = document.id
        screenState.editingDocumentOriginalContent = document.content
        screenState.editingDocumentDraft = document.content
        screenState.editingDocumentOpenedHash = document.contentHash
        screenState.editingDocumentError = nil
    }

    func discardEditing() {
        screenState.editingDocumentId = nil
        screenState.editingDocumentOriginalContent = ""
        screenState.editingDocumentDraft = ""
        screenState.editingDocumentOpenedHash = nil
        screenState.editingDocumentError = nil
    }

    func isEditing(_ document: DocumentTab) -> Bool {
        screenState.editingDocumentId == document.id
    }

    func updateEditingDraft(_ content: String) {
        screenState.editingDocumentDraft = content
    }

    func editingDraft(for document: DocumentTab) -> String {
        isEditing(document) ? screenState.editingDocumentDraft : document.content
    }

    func saveEditingDocument(sourceId: String, leafId: String, document: DocumentTab) async {
        guard isEditing(document), let openedHash = screenState.editingDocumentOpenedHash,
              let groupPath = viewModel?.groupPath else { return }
        let rootPath = URL(fileURLWithPath: groupPath).standardizedFileURL.path
        let documentPath = URL(fileURLWithPath: document.path).standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard documentPath.hasPrefix(prefix) else {
            screenState.editingDocumentError = "The document path is outside the managed source."
            return
        }
        let relativePath = String(documentPath.dropFirst(prefix.count))
        screenState.isSavingDocument = true
        screenState.editingDocumentError = nil
        do {
            let response = try await saveSkillDocumentAction(
                sourceId,
                leafId,
                relativePath,
                openedHash,
                screenState.editingDocumentDraft
            )
            guard response.ok else {
                throw BridgeClientError.commandFailed(
                    response.errors.map(\.message).joined(separator: "\n"),
                    response: response
                )
            }
            toastPresenter(.success, L10n.string("detail.document.saved", locale: .current))
            securityScanTokensByLeafId.removeValue(forKey: leafId)
            screenState.securityScanStateByLeafId.removeValue(forKey: leafId)
            discardEditing()
        } catch {
            screenState.editingDocumentError = error.localizedDescription
        }
        screenState.isSavingDocument = false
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
        if cachedDetailSourceId == sourceId, let cachedDetailRevision {
            return cachedDetailRevision
        }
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

    func setSkillsEnabled(_ skillIds: [String], enabled: Bool, sourceId: String) async {
        await setSkillsEnabledAction(skillIds, enabled, sourceId)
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
