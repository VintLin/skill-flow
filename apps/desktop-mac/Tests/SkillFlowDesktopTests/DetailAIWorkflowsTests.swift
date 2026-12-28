import Foundation
import XCTest

@testable import SkillFlowDesktop

private final class StubDesktopAICommandFacade: DesktopAICommanding, @unchecked Sendable {
    struct RecordedCall {
        let command: BridgeCommand
        let payload: [String: Any]
    }

    private let lock = NSLock()
    private var _calls: [RecordedCall] = []
    private let handler: @Sendable (BridgeCommand, [String: Any]) async throws -> BridgeResponse

    init(handler: @escaping @Sendable (BridgeCommand, [String: Any]) async throws -> BridgeResponse) {
        self.handler = handler
    }

    var calls: [RecordedCall] {
        lock.withLock { _calls }
    }

    private func record(command: BridgeCommand, payload: [String: Any]) {
        lock.withLock {
            _calls.append(RecordedCall(command: command, payload: payload))
        }
    }

    func sendAICommand(_ command: BridgeCommand, payload: [String: AnyCodable]?) async throws -> BridgeResponse {
        let rawPayload = payload?.mapValues(\.value) ?? [:]
        record(command: command, payload: rawPayload)
        return try await handler(command, rawPayload)
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func increment() -> Int {
        lock.withLock {
            value += 1
            return value
        }
    }
}

@MainActor
final class DetailAIWorkflowsTests: XCTestCase {
    private nonisolated static func makeBridgeResponse(command: BridgeCommand, data: [String: Any]) -> BridgeResponse {
        BridgeResponse(
            protocolVersion: "1",
            requestId: "req-test",
            command: command,
            ok: true,
            data: AnyCodable(data),
            warnings: [],
            errors: []
        )
    }

    private func makeWorkingSnapshot(
        targetLanguage: String? = nil,
        autoDraftNotesOnImport: Bool = false,
        enableTagSuggestions: Bool = false
    ) -> AiSnapshot {
        AiSnapshot(
            schemaVersion: 1,
            providers: [
                AiProviderView(
                    id: "openai",
                    name: "OpenAI",
                    kind: .remoteApi,
                    presetId: "openai",
                    regionId: nil,
                    icon: "openai",
                    endpoint: "https://api.openai.com/v1",
                    enabled: true,
                    noKey: false,
                    noList: false,
                    createdAt: nil,
                    updatedAt: nil,
                    status: .connected,
                    apiKeyConfigured: true,
                    apiKeyHint: "sk-***1234",
                    catalog: AiModelCatalog(
                        providerId: "openai",
                        availableModels: ["gpt-4o-mini"],
                        enabledModels: ["gpt-4o-mini"],
                        customModels: [],
                        lastFetchedAt: nil
                    )
                )
            ],
            settings: AiSettings(
                featureBindings: AiFeatureBindings(defaultModelId: "openai::gpt-4o-mini"),
                targetLanguage: targetLanguage,
                autoDraftNotesOnImport: autoDraftNotesOnImport,
                enableTagSuggestions: enableTagSuggestions
            ),
            presets: [],
            hasWorkingProvider: true,
            updatedAt: "2026-04-01T00:00:00Z"
        )
    }

    private func makeIsolatedMemoryStore() throws -> (DesktopWorkspaceMemoryStore, URL) {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("skillflow-detail-ai-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        let suiteName = "com.skillflow.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let store = DesktopWorkspaceMemoryStore(
            stateRootURL: tempRoot,
            suiteUserDefaults: defaults
        )
        return (store, tempRoot)
    }

    private func makeIsolatedGroupTagController(state: DesktopAppState) -> GroupTagController {
        let suiteName = "com.skillflow.tests.tags.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let store = DesktopGroupTagStore(userDefaults: defaults)
        return GroupTagController(
            state: state,
            store: store,
            recommendationsProvider: { [] },
            sourceCanonicalRepo: { _ in nil },
            sourceLocator: { _ in nil },
            randomAccent: { .blue }
        )
    }

    // MARK: - 1. Skill & Group Private Note Drafting

    func testDraftSkillAndGroupPrivateNoteSavesAndTriggersCallback() async throws {
        let state = DesktopAppState()
        state.view.currentRoute = .detail(sourceId: "alpha")
        var noteChangedCount = 0

        let facade = StubDesktopAICommandFacade { command, payload in
            switch command {
            case .aiDraftSkillNote:
                XCTAssertEqual(payload["sourceId"] as? String, "alpha")
                XCTAssertEqual(payload["leafId"] as? String, "leaf-1")
                XCTAssertEqual(payload["language"] as? String, "zh-Hans")
                XCTAssertEqual(payload["force"] as? Bool, false)
                return Self.makeBridgeResponse(
                    command: command,
                    data: [
                        "status": "saved",
                        "key": "skill:alpha\u{0}leaf-1",
                        "text": "帮助快速检索并总结文档。",
                        "source": "ai",
                        "providerId": "openai",
                        "providerName": "OpenAI",
                        "modelId": "gpt-4o-mini",
                    ]
                )
            case .aiDraftGroupNote:
                XCTAssertEqual(payload["sourceId"] as? String, "alpha")
                XCTAssertEqual(payload["language"] as? String, "zh-Hans")
                return Self.makeBridgeResponse(
                    command: command,
                    data: [
                        "status": "saved",
                        "key": "source:alpha",
                        "text": "一组文档效率与检索技能集合。",
                        "source": "ai",
                        "providerId": "openai",
                        "providerName": "OpenAI",
                        "modelId": "gpt-4o-mini",
                    ]
                )
            default:
                XCTFail("Unexpected command: \(command)")
                return Self.makeBridgeResponse(command: command, data: [:])
            }
        }

        let aiViewModel = AIModelsViewModel(commandFacade: facade)
        aiViewModel.snapshot = makeWorkingSnapshot(targetLanguage: "zh-Hans")

        let container = DetailScreenContainer(
            state: state,
            detailSnapshot: { _ in nil },
            onPrivateNoteChanged: { noteChangedCount += 1 },
            aiModelsViewModel: aiViewModel,
            currentDesktopLanguage: { .en }
        )

        let skillRevisionBefore = container.screenState.privateNoteRevision
        let skillResult = await container.draftPrivateNote(sourceId: "alpha", leafId: "leaf-1")
        XCTAssertEqual(skillResult?.isSaved, true)
        XCTAssertEqual(noteChangedCount, 1)
        XCTAssertEqual(container.screenState.privateNoteRevision, skillRevisionBefore + 1)
        XCTAssertFalse(container.isDraftingNote(sourceId: "alpha", leafId: "leaf-1"))

        let groupResult = await container.draftPrivateNote(sourceId: "alpha", leafId: nil)
        XCTAssertEqual(groupResult?.isSaved, true)
        XCTAssertEqual(noteChangedCount, 2)
        XCTAssertEqual(container.screenState.privateNoteRevision, skillRevisionBefore + 2)
        XCTAssertEqual(facade.calls.map(\.command), [.aiDraftSkillNote, .aiDraftGroupNote])
    }

    // MARK: - 2. User-Edited Note Overwrite Confirmation

    func testUserEditedPrivateNotePromptsOverwriteConfirmationBeforeForceReplacing() async {
        let state = DesktopAppState()
        state.view.currentRoute = .detail(sourceId: "alpha")
        var noteChangedCount = 0

        let facade = StubDesktopAICommandFacade { command, payload in
            let force = payload["force"] as? Bool ?? false
            if !force {
                return Self.makeBridgeResponse(
                    command: command,
                    data: [
                        "status": "needs-confirmation",
                        "key": "source:alpha",
                        "existingText": "My hand-written note",
                        "existingSource": "user",
                    ]
                )
            }
            return Self.makeBridgeResponse(
                command: command,
                data: [
                    "status": "saved",
                    "key": "source:alpha",
                    "text": "Fresh AI summary",
                    "source": "ai",
                    "modelId": "gpt-4o-mini",
                ]
            )
        }

        let aiViewModel = AIModelsViewModel(commandFacade: facade)
        aiViewModel.snapshot = makeWorkingSnapshot()

        let container = DetailScreenContainer(
            state: state,
            detailSnapshot: { _ in nil },
            onPrivateNoteChanged: { noteChangedCount += 1 },
            aiModelsViewModel: aiViewModel
        )

        let firstResult = await container.draftPrivateNote(sourceId: "alpha")
        XCTAssertEqual(firstResult?.needsConfirmation, true)
        XCTAssertEqual(noteChangedCount, 0)
        XCTAssertEqual(container.screenState.pendingNoteOverwrite?.sourceId, "alpha")
        XCTAssertNil(container.screenState.pendingNoteOverwrite?.leafId)
        XCTAssertEqual(container.screenState.pendingNoteOverwrite?.existingSource, "user")

        await container.confirmPendingNoteOverwrite()
        XCTAssertNil(container.screenState.pendingNoteOverwrite)
        XCTAssertEqual(noteChangedCount, 1)
        XCTAssertEqual(facade.calls.count, 2)
        XCTAssertEqual(facade.calls[0].payload["force"] as? Bool, false)
        XCTAssertEqual(facade.calls[1].payload["force"] as? Bool, true)
    }

    func testAIAuthoredPrivateNoteAutoRegeneratesWithoutConfirmationPrompt() async {
        let state = DesktopAppState()
        var noteChangedCount = 0

        let facade = StubDesktopAICommandFacade { command, payload in
            let force = payload["force"] as? Bool ?? false
            if !force {
                return Self.makeBridgeResponse(
                    command: command,
                    data: [
                        "status": "needs-confirmation",
                        "key": "source:alpha",
                        "existingText": "Previous AI summary",
                        "existingSource": "ai",
                    ]
                )
            }
            return Self.makeBridgeResponse(
                command: command,
                data: [
                    "status": "saved",
                    "key": "source:alpha",
                    "text": "Updated AI summary",
                    "source": "ai",
                    "modelId": "gpt-4o-mini",
                ]
            )
        }

        let aiViewModel = AIModelsViewModel(commandFacade: facade)
        aiViewModel.snapshot = makeWorkingSnapshot()

        let container = DetailScreenContainer(
            state: state,
            detailSnapshot: { _ in nil },
            onPrivateNoteChanged: { noteChangedCount += 1 },
            aiModelsViewModel: aiViewModel
        )

        let result = await container.draftPrivateNote(sourceId: "alpha")
        XCTAssertEqual(result?.isSaved, true)
        XCTAssertNil(container.screenState.pendingNoteOverwrite)
        XCTAssertEqual(noteChangedCount, 1)
        XCTAssertEqual(facade.calls.count, 2)
        XCTAssertEqual(facade.calls[0].payload["force"] as? Bool, false)
        XCTAssertEqual(facade.calls[1].payload["force"] as? Bool, true)
    }

    func testNoWorkingProviderShowsPromptAndOpensAISettings() async {
        let state = DesktopAppState()
        var toasts: [(ToastStyle, String)] = []
        var openedSettingsCount = 0

        let facade = StubDesktopAICommandFacade { command, _ in
            if command == .aiGetSnapshot {
                return Self.makeBridgeResponse(
                    command: command,
                    data: [
                        "schemaVersion": 1,
                        "providers": [],
                        "settings": [
                            "featureBindings": [:],
                            "autoDraftNotesOnImport": false,
                            "enableTagSuggestions": false,
                        ],
                        "presets": [],
                        "hasWorkingProvider": false,
                    ]
                )
            }
            XCTFail("Should not invoke AI workflow when no working provider exists")
            return Self.makeBridgeResponse(command: command, data: [:])
        }

        let aiViewModel = AIModelsViewModel(commandFacade: facade)
        let container = DetailScreenContainer(
            state: state,
            detailSnapshot: { _ in nil },
            toastPresenter: { style, message in toasts.append((style, message)) },
            aiModelsViewModel: aiViewModel,
            onOpenAISettings: { openedSettingsCount += 1 }
        )

        let result = await container.draftPrivateNote(sourceId: "alpha")
        XCTAssertNil(result)
        XCTAssertEqual(openedSettingsCount, 1)
        XCTAssertEqual(toasts.count, 1)
    }

    // MARK: - 3. Batch Fill Missing Group Notes

    func testFillMissingGroupNotesCallsBridgeReloadsNotesAndShowsSummaryToast() async {
        let state = DesktopAppState()
        var noteChangedCount = 0
        var toasts: [(ToastStyle, String)] = []

        let facade = StubDesktopAICommandFacade { command, payload in
            XCTAssertEqual(command, .aiFillMissingGroupNotes)
            XCTAssertEqual(payload["sourceId"] as? String, "alpha")
            XCTAssertEqual(payload["language"] as? String, "ja")
            return Self.makeBridgeResponse(
                command: command,
                data: [
                    "sourceId": "alpha",
                    "groupNote": ["status": "saved", "text": "グループ概要"],
                    "skillNotes": [
                        ["leafId": "s1", "title": "Skill 1", "status": "saved", "text": "スキル1"],
                        ["leafId": "s2", "title": "Skill 2", "status": "skipped-existing", "text": "User note"],
                    ],
                    "savedCount": 2,
                    "skippedCount": 1,
                    "failedCount": 0,
                ]
            )
        }

        let aiViewModel = AIModelsViewModel(commandFacade: facade)
        aiViewModel.snapshot = makeWorkingSnapshot()

        let container = DetailScreenContainer(
            state: state,
            detailSnapshot: { _ in nil },
            toastPresenter: { style, message in toasts.append((style, message)) },
            onPrivateNoteChanged: { noteChangedCount += 1 },
            aiModelsViewModel: aiViewModel,
            currentDesktopLanguage: { .ja }
        )

        let result = await container.fillMissingGroupNotes(sourceId: "alpha")
        XCTAssertEqual(result?.savedCount, 2)
        XCTAssertEqual(result?.skippedCount, 1)
        XCTAssertEqual(noteChangedCount, 1)
        XCTAssertFalse(container.isFillingMissingNotes(sourceId: "alpha"))
        XCTAssertEqual(toasts.count, 1)
        XCTAssertEqual(toasts.first?.0, .success)
    }

    // MARK: - 4. Document Translatability Classification

    func testIsTranslatableDocumentAcceptsProseAndRejectsFileTreeYamlJsonAndCode() {
        func makeDoc(id: String = "doc", title: String, path: String) -> DocumentTab {
            DocumentTab(
                id: id,
                title: title,
                path: path,
                metadata: [],
                content: "sample content",
                renderCacheKey: "cache:\(id)",
                externalURL: nil
            )
        }

        // Translatable prose
        XCTAssertTrue(DetailScreenContainer.isTranslatableDocument(makeDoc(title: "SKILL.md", path: "/repo/SKILL.md")))
        XCTAssertTrue(DetailScreenContainer.isTranslatableDocument(makeDoc(title: "guide.markdown", path: "/repo/guide.markdown")))
        XCTAssertTrue(DetailScreenContainer.isTranslatableDocument(makeDoc(title: "notes.txt", path: "/repo/notes.txt")))
        XCTAssertTrue(DetailScreenContainer.isTranslatableDocument(makeDoc(title: "README", path: "/repo/README")))

        // Non-translatable views / configs / code
        XCTAssertFalse(DetailScreenContainer.isTranslatableDocument(makeDoc(id: "group:filetree", title: "File Tree", path: "/repo")))
        XCTAssertFalse(DetailScreenContainer.isTranslatableDocument(makeDoc(title: "config.yaml", path: "/repo/config.yaml")))
        XCTAssertFalse(DetailScreenContainer.isTranslatableDocument(makeDoc(title: "config.yml", path: "/repo/config.yml")))
        XCTAssertFalse(DetailScreenContainer.isTranslatableDocument(makeDoc(title: "package.json", path: "/repo/package.json")))
        XCTAssertFalse(DetailScreenContainer.isTranslatableDocument(makeDoc(title: "index.ts", path: "/repo/index.ts")))
        XCTAssertFalse(DetailScreenContainer.isTranslatableDocument(makeDoc(title: "script.py", path: "/repo/script.py")))
        XCTAssertFalse(DetailScreenContainer.isTranslatableDocument(makeDoc(title: "run.sh", path: "/repo/run.sh")))
        XCTAssertFalse(DetailScreenContainer.isTranslatableDocument(makeDoc(title: "App.swift", path: "/repo/App.swift")))
        XCTAssertFalse(DetailScreenContainer.isTranslatableDocument(makeDoc(title: "Cargo.toml", path: "/repo/Cargo.toml")))
    }

    // MARK: - 5. Document Translation Toggle, Cache, Retranslate, and Cancellation

    func testDocumentTranslationCachesTogglesAndSupportsForceRetranslate() async {
        let state = DesktopAppState()
        let callCounter = LockedCounter()

        let facade = StubDesktopAICommandFacade { command, payload in
            XCTAssertEqual(command, .aiTranslateDocument)
            let force = payload["forceRetranslate"] as? Bool ?? false
            let callNo = callCounter.increment()
            return Self.makeBridgeResponse(
                command: command,
                data: [
                    "translatedContent": force ? "# 重新翻译的内容 #\(callNo)" : "# 翻译后的内容 #\(callNo)",
                    "targetLanguage": "zh-Hans",
                    "contentHash": "abc123",
                    "providerId": "openai",
                    "providerName": "OpenAI",
                    "modelId": "gpt-4o-mini",
                    "translatedAt": "2026-04-01T00:00:0\(callNo)Z",
                    "fromCache": false,
                ]
            )
        }

        let aiViewModel = AIModelsViewModel(commandFacade: facade)
        aiViewModel.snapshot = makeWorkingSnapshot(targetLanguage: "zh-Hans")

        let container = DetailScreenContainer(
            state: state,
            detailSnapshot: { _ in nil },
            aiModelsViewModel: aiViewModel
        )

        let doc = DocumentTab(
            id: "skill:doc:1",
            title: "SKILL.md",
            path: "/repo/skills/a/SKILL.md",
            metadata: [],
            content: "# Original Skill\nUse this skill for testing.",
            renderCacheKey: "skill:doc:1:v1",
            externalURL: nil
        )

        // First toggle translates via bridge
        await container.toggleOrTranslateDocument(sourceId: "alpha", leafId: "leaf-1", document: doc)
        XCTAssertTrue(container.isShowingTranslation(documentId: doc.id))
        XCTAssertEqual(container.translationResult(sourceId: "alpha", document: doc)?.translatedContent, "# 翻译后的内容 #1")
        XCTAssertEqual(facade.calls.count, 1)
        XCTAssertEqual(facade.calls[0].payload["forceRetranslate"] as? Bool, false)

        // Second toggle switches back to original without calling bridge
        await container.toggleOrTranslateDocument(sourceId: "alpha", leafId: "leaf-1", document: doc)
        XCTAssertFalse(container.isShowingTranslation(documentId: doc.id))
        XCTAssertEqual(facade.calls.count, 1)

        // Third toggle switches back to cached translation without calling bridge
        await container.toggleOrTranslateDocument(sourceId: "alpha", leafId: "leaf-1", document: doc)
        XCTAssertTrue(container.isShowingTranslation(documentId: doc.id))
        XCTAssertEqual(facade.calls.count, 1)

        // Retranslate forces a fresh bridge call with forceRetranslate: true
        await container.retranslateDocument(sourceId: "alpha", leafId: "leaf-1", document: doc)
        XCTAssertTrue(container.isShowingTranslation(documentId: doc.id))
        XCTAssertEqual(facade.calls.count, 2)
        XCTAssertEqual(facade.calls[1].payload["forceRetranslate"] as? Bool, true)
        XCTAssertEqual(container.translationResult(sourceId: "alpha", document: doc)?.translatedContent, "# 重新翻译的内容 #2")
    }

    func testCancelDocumentTranslationClearsLoadingAndDiscardsInFlightResult() async {
        let state = DesktopAppState()

        let facade = StubDesktopAICommandFacade { command, _ in
            try await Task.sleep(for: .seconds(5))
            return Self.makeBridgeResponse(
                command: command,
                data: [
                    "translatedContent": "# Late result",
                    "targetLanguage": "zh-Hans",
                    "contentHash": "abc123",
                    "providerId": "openai",
                    "providerName": "OpenAI",
                    "modelId": "gpt-4o-mini",
                    "translatedAt": "2026-04-01T00:00:00Z",
                    "fromCache": false,
                ]
            )
        }

        let aiViewModel = AIModelsViewModel(commandFacade: facade)
        aiViewModel.snapshot = makeWorkingSnapshot(targetLanguage: "zh-Hans")

        let container = DetailScreenContainer(
            state: state,
            detailSnapshot: { _ in nil },
            aiModelsViewModel: aiViewModel
        )

        let doc = DocumentTab(
            id: "doc-slow",
            title: "README.md",
            path: "/repo/README.md",
            metadata: [],
            content: "# Slow doc",
            renderCacheKey: "doc-slow:v1",
            externalURL: nil
        )

        let translationTask = Task {
            await container.toggleOrTranslateDocument(sourceId: "alpha", leafId: nil, document: doc)
        }

        // Wait until translating state is active
        for _ in 0..<50 where !container.isTranslatingDocument(documentId: doc.id) {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(container.isTranslatingDocument(documentId: doc.id))

        container.cancelDocumentTranslation(documentId: doc.id)
        await translationTask.value

        XCTAssertFalse(container.isTranslatingDocument(documentId: doc.id))
        XCTAssertFalse(container.isShowingTranslation(documentId: doc.id))
        XCTAssertNil(container.translationResult(sourceId: "alpha", document: doc))
    }

    func testDocumentTranslationInvalidatesOnContentChangeAndTranslatesImmediatelyOnTargetLanguageSwitch() async {
        let state = DesktopAppState()
        let callCounter = LockedCounter()

        let facade = StubDesktopAICommandFacade { command, payload in
            XCTAssertEqual(command, .aiTranslateDocument)
            let targetLanguage = payload["targetLanguage"] as? String ?? "en"
            let content = payload["content"] as? String ?? ""
            let callNo = callCounter.increment()
            return Self.makeBridgeResponse(
                command: command,
                data: [
                    "translatedContent": "[\(targetLanguage)#\(callNo)] \(content)",
                    "targetLanguage": targetLanguage,
                    "contentHash": DetailScreenContainer.contentHash(for: content),
                    "providerId": "openai",
                    "providerName": "OpenAI",
                    "modelId": "gpt-4o-mini",
                    "translatedAt": "2026-04-01T00:00:0\(callNo)Z",
                    "fromCache": false,
                ]
            )
        }

        let aiViewModel = AIModelsViewModel(commandFacade: facade)
        aiViewModel.snapshot = makeWorkingSnapshot(targetLanguage: "zh-Hans")

        let container = DetailScreenContainer(
            state: state,
            detailSnapshot: { _ in nil },
            aiModelsViewModel: aiViewModel
        )

        let docV1 = DocumentTab(
            id: "skill:doc:invalidation",
            title: "SKILL.md",
            path: "/repo/skills/a/SKILL.md",
            metadata: [],
            content: "# Version 1",
            renderCacheKey: "skill:doc:invalidation:v1",
            externalURL: nil
        )

        // Translate v1 to zh-Hans
        await container.toggleOrTranslateDocument(sourceId: "alpha", leafId: "leaf-1", document: docV1)
        XCTAssertTrue(container.isShowingTranslation(documentId: docV1.id))
        XCTAssertEqual(container.translationResult(sourceId: "alpha", document: docV1)?.translatedContent, "[zh-Hans#1] # Version 1")
        XCTAssertEqual(facade.calls.count, 1)

        // Content changes externally -> stale translation is automatically invalidated
        let docV2 = DocumentTab(
            id: "skill:doc:invalidation",
            title: "SKILL.md",
            path: "/repo/skills/a/SKILL.md",
            metadata: [],
            content: "# Version 2 updated",
            renderCacheKey: "skill:doc:invalidation:v2",
            externalURL: nil
        )
        XCTAssertNil(container.translationResult(sourceId: "alpha", document: docV2))

        // First click translates v2 immediately instead of requiring two clicks
        await container.toggleOrTranslateDocument(sourceId: "alpha", leafId: "leaf-1", document: docV2)
        XCTAssertEqual(facade.calls.count, 2)
        XCTAssertTrue(container.isShowingTranslation(documentId: docV2.id))
        XCTAssertEqual(container.translationResult(sourceId: "alpha", document: docV2)?.translatedContent, "[zh-Hans#2] # Version 2 updated")

        // Switch targetLanguage in Settings while showingTranslationByDocId is still true
        aiViewModel.snapshot = makeWorkingSnapshot(targetLanguage: "ja")
        XCTAssertNil(container.translationResult(sourceId: "alpha", document: docV2))

        // Clicking Translate ONCE translates immediately into Japanese
        await container.toggleOrTranslateDocument(sourceId: "alpha", leafId: "leaf-1", document: docV2)
        XCTAssertEqual(facade.calls.count, 3)
        XCTAssertEqual(facade.calls[2].payload["targetLanguage"] as? String, "ja")
        XCTAssertTrue(container.isShowingTranslation(documentId: docV2.id))
        XCTAssertEqual(container.translationResult(sourceId: "alpha", document: docV2)?.translatedContent, "[ja#3] # Version 2 updated")
    }

    // MARK: - 6. Consent-Gated Group Tag Suggestions

    func testTagSuggestionsRequireConsentAndPersistOnlyCheckedCandidates() async {
        let state = DesktopAppState()
        let tagController = makeIsolatedGroupTagController(state: state)
        var toasts: [(ToastStyle, String)] = []

        let facade = StubDesktopAICommandFacade { command, payload in
            XCTAssertEqual(command, .aiSuggestGroupTags)
            XCTAssertEqual(payload["sourceId"] as? String, "alpha")
            return Self.makeBridgeResponse(
                command: command,
                data: [
                    "sourceId": "alpha",
                    "suggestions": [
                        [
                            "title": "Research",
                            "isExisting": true,
                            "accentRawValue": DesktopAccentColor.purple.rawValue,
                            "tagId": "tag-existing-1",
                        ],
                        [
                            "title": "Automation",
                            "isExisting": false,
                            "accentRawValue": DesktopAccentColor.green.rawValue,
                        ],
                    ],
                    "providerId": "openai",
                    "providerName": "OpenAI",
                    "modelId": "gpt-4o-mini",
                ]
            )
        }

        let aiViewModel = AIModelsViewModel(commandFacade: facade)
        aiViewModel.snapshot = makeWorkingSnapshot(enableTagSuggestions: true)

        let container = DetailScreenContainer(
            state: state,
            groupTagController: tagController,
            detailSnapshot: { _ in nil },
            toastPresenter: { style, message in toasts.append((style, message)) },
            aiModelsViewModel: aiViewModel
        )

        XCTAssertTrue(container.isTagSuggestionsEnabled)

        // Requesting suggestions populates candidates without persisting any tags
        await container.requestGroupTagSuggestions(sourceId: "alpha")
        let candidates = container.tagSuggestionCandidates(for: "alpha")
        XCTAssertEqual(candidates.count, 2)
        XCTAssertEqual(container.selectedTagSuggestionIds(for: "alpha").count, 2)
        XCTAssertTrue(container.groupTags(for: "alpha", locale: .init(identifier: "en")).isEmpty)

        // Uncheck the second candidate ("Automation")
        container.toggleTagSuggestionSelection(sourceId: "alpha", suggestionId: candidates[1].id)
        XCTAssertEqual(container.selectedTagSuggestionIds(for: "alpha"), Set([candidates[0].id]))

        // Apply selected persists ONLY "Research" with purple accent
        let appliedCount = container.applySelectedTagSuggestions(sourceId: "alpha", locale: .init(identifier: "en"))
        XCTAssertEqual(appliedCount, 1)
        XCTAssertTrue(container.tagSuggestionCandidates(for: "alpha").isEmpty)
        let persistedTags = container.groupTags(for: "alpha", locale: .init(identifier: "en"))
        XCTAssertEqual(persistedTags.map(\.title), ["Research"])
        XCTAssertEqual(persistedTags.first?.accent, .purple)
        XCTAssertTrue(toasts.contains { $0.0 == .success })
    }

    func testDismissTagSuggestionsWritesNothingAndRespectsFeatureToggle() async {
        let state = DesktopAppState()
        let tagController = makeIsolatedGroupTagController(state: state)

        let facade = StubDesktopAICommandFacade { command, _ in
            return Self.makeBridgeResponse(
                command: command,
                data: [
                    "sourceId": "alpha",
                    "suggestions": [
                        [
                            "title": "Design",
                            "isExisting": false,
                            "accentRawValue": DesktopAccentColor.purple.rawValue,
                        ]
                    ],
                    "providerId": "openai",
                    "providerName": "OpenAI",
                    "modelId": "gpt-4o-mini",
                ]
            )
        }

        let aiViewModel = AIModelsViewModel(commandFacade: facade)
        aiViewModel.snapshot = makeWorkingSnapshot(enableTagSuggestions: false)

        let container = DetailScreenContainer(
            state: state,
            groupTagController: tagController,
            detailSnapshot: { _ in nil },
            aiModelsViewModel: aiViewModel
        )

        // Disabled by default -> no bridge call
        XCTAssertFalse(container.isTagSuggestionsEnabled)
        await container.requestGroupTagSuggestions(sourceId: "alpha")
        XCTAssertTrue(facade.calls.isEmpty)

        // Enable -> request -> dismiss writes nothing
        aiViewModel.snapshot = makeWorkingSnapshot(enableTagSuggestions: true)
        await container.requestGroupTagSuggestions(sourceId: "alpha")
        XCTAssertEqual(container.tagSuggestionCandidates(for: "alpha").count, 1)

        container.dismissTagSuggestions(sourceId: "alpha")
        XCTAssertTrue(container.tagSuggestionCandidates(for: "alpha").isEmpty)
        XCTAssertTrue(container.selectedTagSuggestionIds(for: "alpha").isEmpty)
        XCTAssertTrue(container.groupTags(for: "alpha", locale: .init(identifier: "en")).isEmpty)
    }

    func testPrivateNoteSourceReflectsUserAndAINotesFromWorkspaceStore() throws {
        let (store, tempRoot) = try makeIsolatedMemoryStore()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        store.ensureMigratedFromLegacyDomains()

        let state = DesktopAppState()
        let container = DetailScreenContainer(
            state: state,
            detailSnapshot: { _ in nil },
            workspaceMemoryStore: store
        )

        // Empty initially
        XCTAssertNil(container.privateNoteSource(sourceId: "alpha"))

        // Update desktop.json with an AI-authored note (as the TS bridge writes)
        let desktopFileURL = tempRoot.appendingPathComponent("desktop.json")
        let rawData = try Data(contentsOf: desktopFileURL)
        var jsonObject = try XCTUnwrap(JSONSerialization.jsonObject(with: rawData) as? [String: Any])
        jsonObject["privateNotesByKey"] = [
            "source:alpha": [
                "text": "AI drafted overview",
                "updatedAt": "2026-04-01T00:00:00Z",
                "source": "ai",
            ]
        ]
        let updatedData = try JSONSerialization.data(withJSONObject: jsonObject)
        try updatedData.write(to: desktopFileURL, options: .atomic)

        container.notifyExternalPrivateNotesChanged()
        XCTAssertEqual(container.privateNote(sourceId: "alpha"), "AI drafted overview")
        XCTAssertEqual(container.privateNoteSource(sourceId: "alpha"), "ai")

        // Manual save overwrites source back to user and persists explicit source == "user" on disk
        XCTAssertTrue(container.savePrivateNote("User refined note", sourceId: "alpha"))
        XCTAssertEqual(container.privateNote(sourceId: "alpha"), "User refined note")
        XCTAssertEqual(container.privateNoteSource(sourceId: "alpha"), "user")
        XCTAssertEqual(store.privateNote(for: "source:alpha")?.source, "user")

        let persistedData = try Data(contentsOf: desktopFileURL)
        let persistedJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: persistedData) as? [String: Any])
        let persistedNotes = try XCTUnwrap(persistedJSON["privateNotesByKey"] as? [String: [String: Any]])
        XCTAssertEqual(persistedNotes["source:alpha"]?["source"] as? String, "user")
    }

    func testUnsavedLocalNoteDraftTriggersOverwriteConfirmationBeforeReplacing() async {
        let state = DesktopAppState()
        let facade = StubDesktopAICommandFacade { command, payload in
            XCTAssertEqual(payload["force"] as? Bool, true)
            return Self.makeBridgeResponse(
                command: command,
                data: [
                    "status": "saved",
                    "key": "source:alpha",
                    "text": "AI replacement note",
                    "source": "ai",
                    "modelId": "gpt-4o-mini",
                ]
            )
        }
        let aiViewModel = AIModelsViewModel(commandFacade: facade)
        aiViewModel.snapshot = makeWorkingSnapshot()

        let container = DetailScreenContainer(
            state: state,
            detailSnapshot: { _ in nil },
            aiModelsViewModel: aiViewModel
        )

        // Unsaved draft triggers overwrite confirmation without calling bridge
        let result = await container.draftPrivateNote(
            sourceId: "alpha",
            leafId: nil,
            hasUnsavedDraft: true,
            unsavedDraftText: "My unsaved edit"
        )
        XCTAssertNil(result)
        XCTAssertTrue(facade.calls.isEmpty)
        XCTAssertEqual(container.screenState.pendingNoteOverwrite?.sourceId, "alpha")
        XCTAssertEqual(container.screenState.pendingNoteOverwrite?.existingText, "My unsaved edit")
        XCTAssertEqual(container.screenState.pendingNoteOverwrite?.existingSource, "user")

        // Confirming calls bridge with force == true
        await container.confirmPendingNoteOverwrite()
        XCTAssertNil(container.screenState.pendingNoteOverwrite)
        XCTAssertEqual(facade.calls.count, 1)
        XCTAssertEqual(container.privateNote(sourceId: "alpha"), "AI replacement note")
        XCTAssertEqual(container.privateNoteSource(sourceId: "alpha"), "ai")
    }

    func testCancelPrivateNoteDraftAndFillMissingGroupNotesClearBusyStateCleanly() async {
        let state = DesktopAppState()
        var noteChangedCount = 0
        var toasts: [(ToastStyle, String)] = []

        let facade = StubDesktopAICommandFacade { command, _ in
            try await Task.sleep(for: .seconds(5))
            return Self.makeBridgeResponse(command: command, data: [:])
        }
        let aiViewModel = AIModelsViewModel(commandFacade: facade)
        aiViewModel.snapshot = makeWorkingSnapshot()

        let container = DetailScreenContainer(
            state: state,
            detailSnapshot: { _ in nil },
            toastPresenter: { style, message in toasts.append((style, message)) },
            onPrivateNoteChanged: { noteChangedCount += 1 },
            aiModelsViewModel: aiViewModel
        )

        // 1. Cancel in-flight private note drafting
        let draftTask = Task {
            await container.draftPrivateNote(sourceId: "alpha", leafId: "leaf-1")
        }
        for _ in 0..<50 where !container.isDraftingNote(sourceId: "alpha", leafId: "leaf-1") {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(container.isDraftingNote(sourceId: "alpha", leafId: "leaf-1"))

        container.cancelPrivateNoteDraft(sourceId: "alpha", leafId: "leaf-1")
        let draftResult = await draftTask.value
        XCTAssertNil(draftResult)
        XCTAssertFalse(container.isDraftingNote(sourceId: "alpha", leafId: "leaf-1"))

        // 2. Cancel in-flight batch fill missing group notes
        let fillTask = Task {
            await container.fillMissingGroupNotes(sourceId: "alpha")
        }
        for _ in 0..<50 where !container.isFillingMissingNotes(sourceId: "alpha") {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(container.isFillingMissingNotes(sourceId: "alpha"))

        container.cancelFillMissingGroupNotes(sourceId: "alpha")
        let fillResult = await fillTask.value
        XCTAssertNil(fillResult)
        XCTAssertFalse(container.isFillingMissingNotes(sourceId: "alpha"))
        XCTAssertEqual(noteChangedCount, 0)
        XCTAssertTrue(toasts.isEmpty)
    }

    func testDocumentTranslationIncludesFrontmatterMetadataAndParsesTranslatedMetadata() async {
        let state = DesktopAppState()
        let originalMetadata = [
            MetadataEntry(id: "description:orig", key: "description", value: "Use before creative work: plan carefully."),
            MetadataEntry(id: "name:orig", key: "name", value: "brainstorming"),
        ]
        let doc = DocumentTab(
            id: "skill:brainstorming:SKILL.md",
            title: "SKILL.md",
            path: "/repo/skills/brainstorming/SKILL.md",
            metadata: originalMetadata,
            content: "# Brainstorming\n\nThink before coding.",
            renderCacheKey: "cache:brainstorming",
            externalURL: nil
        )

        let translatedRaw = """
        ---
        description: 适用场景: 在创意开发前先规划。
        name: brainstorming
        ---

        # 头脑风暴

        动手写代码前先思考。
        """

        let facade = StubDesktopAICommandFacade { command, payload in
            XCTAssertEqual(command, .aiTranslateDocument)
            let sentContent = payload["content"] as? String ?? ""
            return Self.makeBridgeResponse(
                command: command,
                data: [
                    "translatedContent": translatedRaw,
                    "targetLanguage": "zh-Hans",
                    "contentHash": DetailScreenContainer.contentHash(for: sentContent),
                    "providerId": "magpie",
                    "providerName": "Magpie",
                    "modelId": "gpt-6.2-sol",
                    "translatedAt": "2026-12-28T07:00:00.000Z",
                    "fromCache": false,
                ]
            )
        }

        let aiViewModel = AIModelsViewModel(commandFacade: facade)
        aiViewModel.snapshot = makeWorkingSnapshot()
        let container = DetailScreenContainer(
            state: state,
            detailSnapshot: { _ in nil },
            aiModelsViewModel: aiViewModel,
            currentDesktopLanguage: { .zhHans }
        )

        await container.toggleOrTranslateDocument(sourceId: "obra-superpowers", leafId: "obra-superpowers:skills/brainstorming", document: doc)

        // 1. Outgoing payload includes serialized YAML frontmatter + body.
        let sent = try! XCTUnwrap(facade.calls.first?.payload["content"] as? String)
        XCTAssertTrue(sent.hasPrefix("---\n"))
        XCTAssertTrue(sent.contains("description: \"Use before creative work: plan carefully.\""))
        XCTAssertTrue(sent.contains("name: \"brainstorming\""))
        XCTAssertTrue(sent.contains("# Brainstorming"))

        // 2. Cached lookup uses the composed (metadata + body) hash.
        let result = try! XCTUnwrap(container.translationResult(sourceId: "obra-superpowers", document: doc))

        // 3. Even with an unquoted ASCII colon inside the translated YAML description,
        // fallback parser extracts both translated metadata entries and clean body.
        let parsed = DetailDocumentParser.parseTranslatedDocument(
            result.translatedContent,
            fallbackMetadata: doc.metadata
        )
        XCTAssertEqual(parsed.metadata.first(where: { $0.key == "name" })?.value, "brainstorming")
        XCTAssertEqual(parsed.metadata.first(where: { $0.key == "description" })?.value, "适用场景: 在创意开发前先规划。")
        XCTAssertEqual(parsed.body, "# 头脑风暴\n\n动手写代码前先思考。")

        // 4. If a model strips frontmatter completely, fallback preserves original metadata safely.
        let strippedFallback = DetailDocumentParser.parseTranslatedDocument(
            "# 头脑风暴\n\n仅正文。",
            fallbackMetadata: doc.metadata
        )
        XCTAssertEqual(strippedFallback.metadata, doc.metadata)
        XCTAssertEqual(strippedFallback.body, "# 头脑风暴\n\n仅正文。")

        // 5. Leading blank lines and CRLF line endings still parse translated frontmatter cleanly.
        let crlfWithLeadingBlank = "\r\n---\r\nname: brainstorming\r\ndescription: \"创意前先思考。\"\r\n---\r\n\r\n# 头脑风暴\r\n"
        let parsedCrlf = DetailDocumentParser.parseTranslatedDocument(
            crlfWithLeadingBlank,
            fallbackMetadata: doc.metadata
        )
        XCTAssertEqual(parsedCrlf.metadata.first(where: { $0.key == "name" })?.value, "brainstorming")
        XCTAssertEqual(parsedCrlf.metadata.first(where: { $0.key == "description" })?.value, "创意前先思考。")
        XCTAssertEqual(parsedCrlf.body, "# 头脑风暴")
    }
}
