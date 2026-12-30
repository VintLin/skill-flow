import CryptoKit
import Foundation

@MainActor
@Observable
final class DetailScreenState {
    struct PendingNoteOverwriteConfirmation: Equatable {
        let sourceId: String
        let leafId: String?
        let existingText: String?
        let existingSource: String?
    }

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
    var privateNoteTextByKey: [String: String] = [:]
    var privateNoteSourceByKey: [String: String] = [:]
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
    var draftingNoteKeys: Set<String> = []
    var fillingMissingNotesSourceIds: Set<String> = []
    var pendingNoteOverwrite: PendingNoteOverwriteConfirmation?
    var translationsByKey: [String: AiDocumentTranslationResult] = [:]
    var showingTranslationByDocId: [String: Bool] = [:]
    var translatingDocIds: Set<String> = []
    var translationRenderRevision: UInt64 = 0
    var isSuggestingTagsByGroup: [String: Bool] = [:]
    var tagSuggestionsByGroup: [String: [AiTagSuggestionItem]] = [:]
    var selectedTagSuggestionIdsByGroup: [String: Set<String>] = [:]
}

@MainActor
final class DetailScreenContainer {
    private let state: DesktopAppState
    private let groupTagController: GroupTagController
    private let detailSnapshot: (String) -> DetailViewModel.Snapshot?
    private let authorMemberSourceIdsProvider: (String) -> [String]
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
    private let aiModelsViewModel: AIModelsViewModel?
    private let currentDesktopLanguage: () -> DesktopLanguage
    private let onOpenAISettings: (() -> Void)?
    private let workspaceMemoryStore: DesktopWorkspaceMemoryStore
    private var cachedDetailSourceId: String?
    private var cachedDetailRevision: String?
    var onRenameGroup: ((String, String, String) -> Void)?
    var onEditVirtualGroupMembers: ((String) -> Void)?
    var onUpdateLinkedSource: ((String) async -> Void)?
    var onRelocateLinkedSource: ((String, String) async -> Void)?
    var onDeleteLinkedSource: ((String, SourceRemovalDisposition?) async -> Void)?
    var onOpenGroupDetail: ((String) -> Void)?
    var onUpgradeLegacyCollection: ((String) -> Void)?
    var localGitAssociationForSource: ((String) -> LocalGitAssociationGroup?)?
    var convertingLocalGitAssociationId: (() -> String?)?
    var onConvertLocalGitAssociation: ((LocalGitAssociationGroup) async -> Void)?
    private var cachedDetailViewModel: DetailViewModel?
    private var cachedDocumentsByRenderCacheKey: [String: DocumentTab] = [:]
    private var documentTasksByRenderCacheKey: [String: Task<DocumentTab?, Never>] = [:]
    private var noteDraftTasksByKey: [String: Task<AiDraftNoteResult?, Never>] = [:]
    private var noteDraftTokensByKey: [String: UUID] = [:]
    private var fillMissingNotesTasksBySourceId: [String: Task<AiFillMissingNotesResult?, Never>] = [:]
    private var fillMissingNotesTokensBySourceId: [String: UUID] = [:]
    private var translationTasksByDocId: [String: Task<Void, Never>] = [:]
    private var translationTokensByDocId: [String: UUID] = [:]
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
        authorMemberSourceIds: @escaping (String) -> [String] = { _ in [] },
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
        onDeleteLinkedSource: ((String, SourceRemovalDisposition?) async -> Void)? = nil,
        onOpenGroupDetail: ((String) -> Void)? = nil,
        onUpgradeLegacyCollection: ((String) -> Void)? = nil,
        localGitAssociationForSource: ((String) -> LocalGitAssociationGroup?)? = nil,
        convertingLocalGitAssociationId: (() -> String?)? = nil,
        onConvertLocalGitAssociation: ((LocalGitAssociationGroup) async -> Void)? = nil,
        aiModelsViewModel: AIModelsViewModel? = nil,
        currentDesktopLanguage: @escaping () -> DesktopLanguage = { .en },
        onOpenAISettings: (() -> Void)? = nil,
        workspaceMemoryStore: DesktopWorkspaceMemoryStore = .makeShared()
    ) {
        self.state = state
        self.groupTagController = groupTagController
        self.detailSnapshot = detailSnapshot
        self.authorMemberSourceIdsProvider = authorMemberSourceIds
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
        self.aiModelsViewModel = aiModelsViewModel
        self.currentDesktopLanguage = currentDesktopLanguage
        self.onOpenAISettings = onOpenAISettings
        self.workspaceMemoryStore = workspaceMemoryStore
        self.onRenameGroup = onRenameGroup
        self.onEditVirtualGroupMembers = onEditVirtualGroupMembers
        self.onUpdateLinkedSource = onUpdateLinkedSource
        self.onRelocateLinkedSource = onRelocateLinkedSource
        self.onDeleteLinkedSource = onDeleteLinkedSource
        self.onOpenGroupDetail = onOpenGroupDetail
        self.onUpgradeLegacyCollection = onUpgradeLegacyCollection
        self.localGitAssociationForSource = localGitAssociationForSource
        self.convertingLocalGitAssociationId = convertingLocalGitAssociationId
        self.onConvertLocalGitAssociation = onConvertLocalGitAssociation
        reloadPrivateNotesCache()
    }

    convenience init(
        state: DesktopAppState,
        detailSnapshot: @escaping (String) -> DetailViewModel.Snapshot?,
        authorMemberSourceIds: @escaping (String) -> [String] = { _ in [] },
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
        aiModelsViewModel: AIModelsViewModel? = nil,
        currentDesktopLanguage: @escaping () -> DesktopLanguage = { .en },
        onOpenAISettings: (() -> Void)? = nil,
        workspaceMemoryStore: DesktopWorkspaceMemoryStore = .makeShared()
    ) {
        self.init(
            state: state,
            groupTagController: Self.defaultGroupTagController(state: state),
            detailSnapshot: detailSnapshot,
            authorMemberSourceIds: authorMemberSourceIds,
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
            onRenameGroup: onRenameGroup,
            aiModelsViewModel: aiModelsViewModel,
            currentDesktopLanguage: currentDesktopLanguage,
            onOpenAISettings: onOpenAISettings,
            workspaceMemoryStore: workspaceMemoryStore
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

    func notifyExternalPrivateNotesChanged() {
        reloadPrivateNotesCache()
        screenState.privateNoteRevision &+= 1
    }

    private func reloadPrivateNotesCache() {
        let notes = workspaceMemoryStore.privateNotes
        var texts: [String: String] = [:]
        var sources: [String: String] = [:]
        texts.reserveCapacity(notes.count)
        sources.reserveCapacity(notes.count)
        for (key, note) in notes {
            let trimmed = note.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                texts[key] = note.text
                sources[key] = note.source ?? "user"
            }
        }
        screenState.privateNoteTextByKey = texts
        screenState.privateNoteSourceByKey = sources
    }

    static func privateNoteKey(sourceId: String, leafId: String? = nil) -> String {
        leafId.map { "skill:\(sourceId)\u{0}\($0)" } ?? "source:\(sourceId)"
    }

    func privateNote(sourceId: String, leafId: String? = nil) -> String {
        _ = screenState.privateNoteRevision
        let key = Self.privateNoteKey(sourceId: sourceId, leafId: leafId)
        return screenState.privateNoteTextByKey[key] ?? ""
    }

    func privateNoteSource(sourceId: String, leafId: String? = nil) -> String? {
        _ = screenState.privateNoteRevision
        let key = Self.privateNoteKey(sourceId: sourceId, leafId: leafId)
        return screenState.privateNoteSourceByKey[key]
    }

    @discardableResult
    func savePrivateNote(_ text: String, sourceId: String, leafId: String? = nil) -> Bool {
        let key = Self.privateNoteKey(sourceId: sourceId, leafId: leafId)
        let saved = workspaceMemoryStore.savePrivateNote(text, for: key)
        if saved {
            let normalizedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if normalizedText.isEmpty {
                screenState.privateNoteTextByKey.removeValue(forKey: key)
                screenState.privateNoteSourceByKey.removeValue(forKey: key)
            } else {
                screenState.privateNoteTextByKey[key] = normalizedText
                screenState.privateNoteSourceByKey[key] = "user"
            }
            screenState.privateNoteRevision &+= 1
            onPrivateNoteChanged()
        } else {
            toastPresenter(.error, L10n.string("toast.save.failed", locale: .current, arguments: [""]))
        }
        return saved
    }

    // MARK: - AI Private Notes, Document Translation & Tag Suggestions

    var hasAIModelsSupport: Bool {
        aiModelsViewModel != nil
    }

    var isTagSuggestionsEnabled: Bool {
        aiModelsViewModel?.enableTagSuggestions == true
    }

    var resolvedAITargetLanguage: String {
        aiModelsViewModel?.resolvedTargetLanguage(for: currentDesktopLanguage())
            ?? currentDesktopLanguage().localeIdentifier
    }

    private func ensureWorkingAIProvider() async -> AIModelsViewModel? {
        let locale = currentDesktopLanguage().locale
        guard let aiModelsViewModel else {
            toastPresenter(.neutral, L10n.string("detail.ai.note.configure_prompt", locale: locale))
            onOpenAISettings?()
            return nil
        }
        if aiModelsViewModel.snapshot == .empty {
            await aiModelsViewModel.loadSnapshot()
        }
        guard aiModelsViewModel.hasWorkingProvider else {
            toastPresenter(.neutral, L10n.string("detail.ai.note.configure_prompt", locale: locale))
            onOpenAISettings?()
            return nil
        }
        return aiModelsViewModel
    }

    func isDraftingNote(sourceId: String, leafId: String? = nil) -> Bool {
        screenState.draftingNoteKeys.contains(Self.privateNoteKey(sourceId: sourceId, leafId: leafId))
    }

    func isFillingMissingNotes(sourceId: String) -> Bool {
        screenState.fillingMissingNotesSourceIds.contains(sourceId)
    }

    @discardableResult
    func draftPrivateNote(
        sourceId: String,
        leafId: String? = nil,
        force: Bool = false,
        hasUnsavedDraft: Bool = false,
        unsavedDraftText: String? = nil
    ) async -> AiDraftNoteResult? {
        guard let aiModels = await ensureWorkingAIProvider() else { return nil }
        if !force, hasUnsavedDraft {
            screenState.pendingNoteOverwrite = DetailScreenState.PendingNoteOverwriteConfirmation(
                sourceId: sourceId,
                leafId: leafId,
                existingText: unsavedDraftText,
                existingSource: "user"
            )
            return nil
        }
        let noteKey = Self.privateNoteKey(sourceId: sourceId, leafId: leafId)
        guard !screenState.draftingNoteKeys.contains(noteKey) else { return nil }
        let launchToken = UUID()
        noteDraftTokensByKey[noteKey] = launchToken
        screenState.draftingNoteKeys.insert(noteKey)

        let language = aiModels.resolvedTargetLanguage(for: currentDesktopLanguage())
        let task = Task<AiDraftNoteResult?, Never> { @MainActor [weak self] in
            guard let self else { return nil }
            defer {
                if self.noteDraftTokensByKey[noteKey] == launchToken {
                    self.noteDraftTokensByKey.removeValue(forKey: noteKey)
                    self.screenState.draftingNoteKeys.remove(noteKey)
                    self.noteDraftTasksByKey.removeValue(forKey: noteKey)
                }
            }
            do {
                var result: AiDraftNoteResult
                if let leafId {
                    result = try await aiModels.draftSkillNote(
                        sourceId: sourceId,
                        leafId: leafId,
                        language: language,
                        force: force
                    )
                } else {
                    result = try await aiModels.draftGroupNote(
                        sourceId: sourceId,
                        language: language,
                        force: force
                    )
                }
                guard !Task.isCancelled else { return nil }

                if result.needsConfirmation {
                    if !force, result.existingSource == "ai" {
                        if let leafId {
                            result = try await aiModels.draftSkillNote(
                                sourceId: sourceId,
                                leafId: leafId,
                                language: language,
                                force: true
                            )
                        } else {
                            result = try await aiModels.draftGroupNote(
                                sourceId: sourceId,
                                language: language,
                                force: true
                            )
                        }
                        guard !Task.isCancelled else { return nil }
                    } else {
                        self.screenState.pendingNoteOverwrite = DetailScreenState.PendingNoteOverwriteConfirmation(
                            sourceId: sourceId,
                            leafId: leafId,
                            existingText: result.existingText,
                            existingSource: result.existingSource
                        )
                        return result
                    }
                }

                if result.isSaved {
                    if self.screenState.pendingNoteOverwrite?.sourceId == sourceId,
                       self.screenState.pendingNoteOverwrite?.leafId == leafId {
                        self.screenState.pendingNoteOverwrite = nil
                    }
                    self.reloadPrivateNotesCache()
                    if let savedText = result.text,
                       !savedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.screenState.privateNoteTextByKey[noteKey] = savedText
                        self.screenState.privateNoteSourceByKey[noteKey] = result.source ?? "ai"
                    }
                    self.screenState.privateNoteRevision &+= 1
                    self.onPrivateNoteChanged()
                }
                return result
            } catch is CancellationError {
                return nil
            } catch {
                guard !Task.isCancelled else { return nil }
                self.toastPresenter(.error, error.localizedDescription)
                return nil
            }
        }
        noteDraftTasksByKey[noteKey] = task
        return await task.value
    }

    func cancelPrivateNoteDraft(sourceId: String, leafId: String? = nil) {
        let noteKey = Self.privateNoteKey(sourceId: sourceId, leafId: leafId)
        noteDraftTokensByKey.removeValue(forKey: noteKey)
        noteDraftTasksByKey[noteKey]?.cancel()
        noteDraftTasksByKey.removeValue(forKey: noteKey)
        screenState.draftingNoteKeys.remove(noteKey)
    }

    func confirmPendingNoteOverwrite() async {
        guard let pending = screenState.pendingNoteOverwrite else { return }
        screenState.pendingNoteOverwrite = nil
        _ = await draftPrivateNote(sourceId: pending.sourceId, leafId: pending.leafId, force: true)
    }

    func cancelPendingNoteOverwrite() {
        screenState.pendingNoteOverwrite = nil
    }

    @discardableResult
    func fillMissingGroupNotes(sourceId: String) async -> AiFillMissingNotesResult? {
        guard let aiModels = await ensureWorkingAIProvider() else { return nil }
        guard !screenState.fillingMissingNotesSourceIds.contains(sourceId) else { return nil }
        let launchToken = UUID()
        fillMissingNotesTokensBySourceId[sourceId] = launchToken
        screenState.fillingMissingNotesSourceIds.insert(sourceId)

        let language = aiModels.resolvedTargetLanguage(for: currentDesktopLanguage())
        let task = Task<AiFillMissingNotesResult?, Never> { @MainActor [weak self] in
            guard let self else { return nil }
            defer {
                if self.fillMissingNotesTokensBySourceId[sourceId] == launchToken {
                    self.fillMissingNotesTokensBySourceId.removeValue(forKey: sourceId)
                    self.screenState.fillingMissingNotesSourceIds.remove(sourceId)
                    self.fillMissingNotesTasksBySourceId.removeValue(forKey: sourceId)
                }
            }
            do {
                let result = try await aiModels.fillMissingGroupNotes(sourceId: sourceId, language: language)
                guard !Task.isCancelled else { return nil }
                self.reloadPrivateNotesCache()
                self.screenState.privateNoteRevision &+= 1
                self.onPrivateNoteChanged()
                self.toastPresenter(
                    .success,
                    L10n.string(
                        "detail.ai.note.fill_result",
                        locale: self.currentDesktopLanguage().locale,
                        arguments: [result.savedCount, result.skippedCount]
                    )
                )
                return result
            } catch is CancellationError {
                return nil
            } catch {
                guard !Task.isCancelled else { return nil }
                self.toastPresenter(.error, error.localizedDescription)
                return nil
            }
        }
        fillMissingNotesTasksBySourceId[sourceId] = task
        return await task.value
    }

    func cancelFillMissingGroupNotes(sourceId: String) {
        fillMissingNotesTasksBySourceId[sourceId]?.cancel()
        fillMissingNotesTasksBySourceId.removeValue(forKey: sourceId)
        screenState.fillingMissingNotesSourceIds.remove(sourceId)
    }

    private static let translatableExtensions: Set<String> = [
        "md", "markdown", "txt",
    ]

    private static let translatableExtensionlessNames: Set<String> = [
        "README", "CHANGELOG", "LICENSE", "NOTICE", "NOTES", "CONTRIBUTING", "AUTHORS",
    ]

    static func isTranslatableDocument(_ document: DetailViewModel.DocumentTab) -> Bool {
        if document.id == "group:filetree" {
            return false
        }
        if document.isYAML {
            return false
        }
        if document.isMarkdown {
            return true
        }
        let pathURL = URL(fileURLWithPath: document.path)
        let pathExt = pathURL.pathExtension.lowercased()
        if !pathExt.isEmpty {
            return translatableExtensions.contains(pathExt)
        }
        let titleURL = URL(fileURLWithPath: document.title)
        let titleExt = titleURL.pathExtension.lowercased()
        if !titleExt.isEmpty {
            return translatableExtensions.contains(titleExt)
        }
        let fileName = pathURL.lastPathComponent.uppercased()
        if translatableExtensionlessNames.contains(fileName) {
            return true
        }
        return translatableExtensionlessNames.contains(document.title.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
    }

    nonisolated static func translatableSourceContent(for document: DetailViewModel.DocumentTab) -> String {
        DetailDocumentParser.compose(metadata: document.metadata, body: document.content)
    }

    nonisolated static func contentHash(for content: String) -> String {
        let digest = SHA256.hash(data: Data(content.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func translationCacheKey(
        sourceId: String,
        documentId: String,
        contentHash: String,
        targetLanguage: String
    ) -> String {
        "\(sourceId)::\(documentId)::\(contentHash)::\(targetLanguage)"
    }

    func translationResult(
        sourceId: String,
        document: DetailViewModel.DocumentTab
    ) -> AiDocumentTranslationResult? {
        let sourceContent = Self.translatableSourceContent(for: document)
        let key = Self.translationCacheKey(
            sourceId: sourceId,
            documentId: document.id,
            contentHash: Self.contentHash(for: sourceContent),
            targetLanguage: resolvedAITargetLanguage
        )
        return screenState.translationsByKey[key]
    }

    func isShowingTranslation(documentId: String) -> Bool {
        screenState.showingTranslationByDocId[documentId] == true
    }

    func isTranslatingDocument(documentId: String) -> Bool {
        screenState.translatingDocIds.contains(documentId)
    }

    func toggleOrTranslateDocument(
        sourceId: String,
        leafId: String? = nil,
        document: DetailViewModel.DocumentTab
    ) async {
        guard Self.isTranslatableDocument(document), document.isLoaded else { return }
        let targetLanguage = resolvedAITargetLanguage
        let sourceContent = Self.translatableSourceContent(for: document)
        let key = Self.translationCacheKey(
            sourceId: sourceId,
            documentId: document.id,
            contentHash: Self.contentHash(for: sourceContent),
            targetLanguage: targetLanguage
        )
        if screenState.showingTranslationByDocId[document.id] == true,
           screenState.translationsByKey[key] != nil {
            screenState.showingTranslationByDocId[document.id] = false
            return
        }
        if screenState.translationsByKey[key] != nil {
            screenState.showingTranslationByDocId[document.id] = true
            return
        }
        await startDocumentTranslation(
            sourceId: sourceId,
            leafId: leafId,
            document: document,
            forceRetranslate: false
        )
    }

    func retranslateDocument(
        sourceId: String,
        leafId: String? = nil,
        document: DetailViewModel.DocumentTab
    ) async {
        guard Self.isTranslatableDocument(document), document.isLoaded else { return }
        await startDocumentTranslation(
            sourceId: sourceId,
            leafId: leafId,
            document: document,
            forceRetranslate: true
        )
    }

    func cancelDocumentTranslation(documentId: String) {
        translationTokensByDocId.removeValue(forKey: documentId)
        translationTasksByDocId[documentId]?.cancel()
        translationTasksByDocId.removeValue(forKey: documentId)
        screenState.translatingDocIds.remove(documentId)
    }

    private func startDocumentTranslation(
        sourceId: String,
        leafId: String?,
        document: DetailViewModel.DocumentTab,
        forceRetranslate: Bool
    ) async {
        guard let aiModels = await ensureWorkingAIProvider() else { return }
        translationTasksByDocId[document.id]?.cancel()

        let launchToken = UUID()
        translationTokensByDocId[document.id] = launchToken
        let targetLanguage = aiModels.resolvedTargetLanguage(for: currentDesktopLanguage())
        let sourceContent = Self.translatableSourceContent(for: document)
        let cacheKey = Self.translationCacheKey(
            sourceId: sourceId,
            documentId: document.id,
            contentHash: Self.contentHash(for: sourceContent),
            targetLanguage: targetLanguage
        )
        let relativePath = relativeDocumentPath(for: document)

        screenState.translatingDocIds.insert(document.id)
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.translationTokensByDocId[document.id] == launchToken {
                    self.translationTokensByDocId.removeValue(forKey: document.id)
                    self.screenState.translatingDocIds.remove(document.id)
                    self.translationTasksByDocId.removeValue(forKey: document.id)
                }
            }
            do {
                let result = try await aiModels.translateDocument(
                    sourceId: sourceId,
                    leafId: leafId,
                    relativePath: relativePath,
                    content: sourceContent,
                    targetLanguage: targetLanguage,
                    forceRetranslate: forceRetranslate
                )
                guard !Task.isCancelled else { return }
                self.screenState.translationsByKey[cacheKey] = result
                self.screenState.showingTranslationByDocId[document.id] = true
                self.screenState.translationRenderRevision &+= 1
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.toastPresenter(.error, error.localizedDescription)
            }
        }
        translationTasksByDocId[document.id] = task
        await task.value
    }

    private func relativeDocumentPath(for document: DetailViewModel.DocumentTab) -> String {
        guard let groupPath = viewModel?.groupPath, !groupPath.isEmpty else {
            return document.title
        }
        let rootPath = URL(fileURLWithPath: groupPath).standardizedFileURL.path
        let docPath = URL(fileURLWithPath: document.path).standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        if docPath.hasPrefix(prefix) {
            return String(docPath.dropFirst(prefix.count))
        }
        return document.title
    }

    private func invalidateTranslations(forDocumentId documentId: String) {
        let marker = "::\(documentId)::"
        screenState.translationsByKey = screenState.translationsByKey.filter { !$0.key.contains(marker) }
        screenState.showingTranslationByDocId[documentId] = false
    }

    func isSuggestingTags(for sourceId: String) -> Bool {
        screenState.isSuggestingTagsByGroup[sourceId] == true
    }

    func tagSuggestionCandidates(for sourceId: String) -> [AiTagSuggestionItem] {
        screenState.tagSuggestionsByGroup[sourceId] ?? []
    }

    func selectedTagSuggestionIds(for sourceId: String) -> Set<String> {
        screenState.selectedTagSuggestionIdsByGroup[sourceId] ?? []
    }

    func requestGroupTagSuggestions(sourceId: String) async {
        guard let aiModels = await ensureWorkingAIProvider() else { return }
        guard aiModels.enableTagSuggestions else { return }
        guard screenState.isSuggestingTagsByGroup[sourceId] != true else { return }

        screenState.isSuggestingTagsByGroup[sourceId] = true
        defer { screenState.isSuggestingTagsByGroup[sourceId] = false }

        do {
            let result = try await aiModels.suggestGroupTags(sourceId: sourceId)
            if result.suggestions.isEmpty {
                screenState.tagSuggestionsByGroup.removeValue(forKey: sourceId)
                screenState.selectedTagSuggestionIdsByGroup.removeValue(forKey: sourceId)
                toastPresenter(.neutral, L10n.string("detail.ai.tags.empty", locale: currentDesktopLanguage().locale))
            } else {
                screenState.tagSuggestionsByGroup[sourceId] = result.suggestions
                screenState.selectedTagSuggestionIdsByGroup[sourceId] = Set(result.suggestions.map(\.id))
            }
        } catch is CancellationError {
            return
        } catch {
            toastPresenter(.error, error.localizedDescription)
        }
    }

    func toggleTagSuggestionSelection(sourceId: String, suggestionId: String) {
        var selected = screenState.selectedTagSuggestionIdsByGroup[sourceId] ?? []
        if selected.contains(suggestionId) {
            selected.remove(suggestionId)
        } else {
            selected.insert(suggestionId)
        }
        screenState.selectedTagSuggestionIdsByGroup[sourceId] = selected
    }

    @discardableResult
    func applySelectedTagSuggestions(sourceId: String, locale: Locale = .current) -> Int {
        let candidates = screenState.tagSuggestionsByGroup[sourceId] ?? []
        let selectedIds = screenState.selectedTagSuggestionIdsByGroup[sourceId] ?? []
        let chosen = candidates.filter { selectedIds.contains($0.id) }

        var appliedCount = 0
        for item in chosen {
            let result = addCustomTag(item.title, accent: item.accent, toSourceId: sourceId, locale: locale)
            if result == .added {
                appliedCount += 1
            }
        }

        screenState.tagSuggestionsByGroup.removeValue(forKey: sourceId)
        screenState.selectedTagSuggestionIdsByGroup.removeValue(forKey: sourceId)

        if appliedCount > 0 {
            toastPresenter(.success, L10n.string("detail.ai.tags.applied", locale: locale, arguments: [appliedCount]))
        }
        return appliedCount
    }

    func dismissTagSuggestions(sourceId: String) {
        screenState.tagSuggestionsByGroup.removeValue(forKey: sourceId)
        screenState.selectedTagSuggestionIdsByGroup.removeValue(forKey: sourceId)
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
            invalidateTranslations(forDocumentId: document.id)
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

    private func authorMemberSourceIds(for sourceId: String) -> [String]? {
        guard AuthorGroupingResolver.authorKey(fromAuthorGroupId: sourceId) != nil else {
            return nil
        }
        let ids = authorMemberSourceIdsProvider(sourceId)
        return ids.isEmpty ? nil : ids
    }

    func groupTags(for sourceId: String, locale: Locale) -> [GroupTagDisplayItem] {
        if let memberIds = authorMemberSourceIds(for: sourceId) {
            return groupTagController.resolvedTags(forSourceIds: memberIds, locale: locale)
        }
        return groupTagController.resolvedTags(forSourceId: sourceId, locale: locale)
    }

    func tagSuggestions(for sourceId: String, locale: Locale) -> [GroupTagDisplayItem] {
        if let memberIds = authorMemberSourceIds(for: sourceId) {
            return groupTagController.tagSuggestions(
                sourceIds: state.workspace.sourceIds,
                forMemberSourceIds: memberIds,
                locale: locale
            )
        }
        return groupTagController.tagSuggestions(
            sourceIds: state.workspace.sourceIds,
            excluding: sourceId,
            locale: locale
        )
    }

    func canAddTag(for sourceId: String, locale: Locale) -> Bool {
        if let memberIds = authorMemberSourceIds(for: sourceId) {
            return groupTagController.canAddTag(forSourceIds: memberIds, locale: locale)
        }
        return groupTagController.canAddTag(forSourceId: sourceId, locale: locale)
    }

    func hasTags(for sourceId: String, locale: Locale) -> Bool {
        !groupTags(for: sourceId, locale: locale).isEmpty
    }

    func addCustomTag(_ title: String, accent: DesktopAccentColor?, toSourceId sourceId: String, locale: Locale) -> GroupTagMutationResult {
        let result: GroupTagMutationResult
        if let memberIds = authorMemberSourceIds(for: sourceId) {
            result = groupTagController.addCustomTag(title, accent: accent, toSourceIds: memberIds, locale: locale)
        } else {
            result = groupTagController.addCustomTag(title, accent: accent, toSourceId: sourceId, locale: locale)
        }
        if let message = result.toastMessage(locale: locale) {
            toastPresenter(.neutral, message)
        }
        return result
    }

    func removeCustomTag(_ tagID: String, fromSourceId sourceId: String, locale: Locale) {
        let result: GroupTagMutationResult
        if let memberIds = authorMemberSourceIds(for: sourceId) {
            result = groupTagController.removeCustomTag(tagID, fromSourceIds: memberIds, locale: locale)
        } else {
            result = groupTagController.removeCustomTag(tagID, fromSourceId: sourceId, locale: locale)
        }
        if let message = result.toastMessage(locale: locale) {
            toastPresenter(.neutral, message)
        }
    }

    func selectSource(_ sourceId: String) async {
        await selectSourceAction(sourceId)
    }

    func enterDetail(sourceId: String) async {
        guard self.sourceId == sourceId else { return }
        if let aiModelsViewModel, aiModelsViewModel.snapshot == .empty {
            Task { @MainActor in
                await aiModelsViewModel.loadSnapshot()
            }
        }
        notifyExternalPrivateNotesChanged()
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
