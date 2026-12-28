import Foundation
import Observation

protocol DesktopAICommanding: Sendable {
    func sendAICommand(_ command: BridgeCommand, payload: [String: AnyCodable]?) async throws -> BridgeResponse
}

extension BridgeClient: DesktopAICommanding {}

enum AiTargetLanguageOption: String, CaseIterable, Identifiable, Sendable {
    case followUI = "follow-ui"
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case en = "en"
    case ja = "ja"
    case ko = "ko"

    var id: String { rawValue }
}

@MainActor
@Observable
final class AIModelsViewModel {
    private let commandFacade: any DesktopAICommanding
    private let onConfigChanged: (() -> Void)?

    var snapshot: AiSnapshot = .empty
    var isLoading = false
    var lastError: String?
    var testingConnectionProviderIds: Set<String> = []
    var fetchingModelsProviderIds: Set<String> = []
    var testingModelKeys: Set<String> = []
    var connectionTestByProviderId: [String: AiConnectionTestResult] = [:]
    var modelTestByKey: [String: AiConnectionTestResult] = [:]

    init(
        commandFacade: any DesktopAICommanding,
        onConfigChanged: (() -> Void)? = nil
    ) {
        self.commandFacade = commandFacade
        self.onConfigChanged = onConfigChanged
    }

    var hasWorkingProvider: Bool {
        snapshot.hasWorkingProvider
    }

    var enableTagSuggestions: Bool {
        snapshot.settings.enableTagSuggestions
    }

    var autoDraftNotesOnImport: Bool {
        snapshot.settings.autoDraftNotesOnImport
    }

    var targetLanguageSettingValue: String {
        snapshot.settings.targetLanguage ?? AiTargetLanguageOption.followUI.rawValue
    }

    func resolvedTargetLanguage(for desktopLanguage: DesktopLanguage) -> String {
        if let override = snapshot.settings.targetLanguage?.trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty,
           override != AiTargetLanguageOption.followUI.rawValue {
            return override
        }
        return desktopLanguage.localeIdentifier
    }

    func loadSnapshot() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let response = try await commandFacade.sendAICommand(.aiGetSnapshot, payload: nil)
            snapshot = try AiPayloadCodec.decode(AiSnapshot.self, from: response)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    @discardableResult
    func upsertProvider(
        id: String? = nil,
        presetId: String? = nil,
        name: String? = nil,
        kind: AiProviderKind? = nil,
        regionId: String? = nil,
        icon: String? = nil,
        endpoint: String? = nil,
        enabled: Bool? = nil,
        noKey: Bool? = nil,
        apiKey: String? = nil,
        enabledModels: [String]? = nil
    ) async throws -> AiProviderView {
        var payload: [String: AnyCodable] = [:]
        if let id { payload["id"] = AnyCodable(id) }
        if let presetId { payload["presetId"] = AnyCodable(presetId) }
        if let name { payload["name"] = AnyCodable(name) }
        if let kind { payload["kind"] = AnyCodable(kind.rawValue) }
        if let regionId { payload["regionId"] = AnyCodable(regionId) }
        if let icon { payload["icon"] = AnyCodable(icon) }
        if let endpoint { payload["endpoint"] = AnyCodable(endpoint) }
        if let enabled { payload["enabled"] = AnyCodable(enabled) }
        if let noKey { payload["noKey"] = AnyCodable(noKey) }
        if let apiKey { payload["apiKey"] = AnyCodable(apiKey) }
        if let enabledModels { payload["enabledModels"] = AnyCodable(enabledModels) }

        let response = try await commandFacade.sendAICommand(.aiUpsertProvider, payload: payload)
        let provider = try AiPayloadCodec.decodeNested(AiProviderView.self, key: "provider", from: response)
        snapshot = try AiPayloadCodec.decodeNested(AiSnapshot.self, key: "snapshot", from: response)
        lastError = nil
        onConfigChanged?()
        return provider
    }

    func deleteProvider(providerId: String) async throws {
        let response = try await commandFacade.sendAICommand(
            .aiDeleteProvider,
            payload: ["providerId": AnyCodable(providerId)]
        )
        snapshot = try AiPayloadCodec.decodeNested(AiSnapshot.self, key: "snapshot", from: response)
        connectionTestByProviderId.removeValue(forKey: providerId)
        lastError = nil
        onConfigChanged?()
    }

    func setProviderRegion(providerId: String, regionId: String) async throws {
        let response = try await commandFacade.sendAICommand(
            .aiSetProviderRegion,
            payload: [
                "providerId": AnyCodable(providerId),
                "regionId": AnyCodable(regionId),
            ]
        )
        snapshot = try AiPayloadCodec.decodeNested(AiSnapshot.self, key: "snapshot", from: response)
        onConfigChanged?()
    }

    func toggleProvider(providerId: String, enabled: Bool) async throws {
        let response = try await commandFacade.sendAICommand(
            .aiToggleProvider,
            payload: [
                "providerId": AnyCodable(providerId),
                "enabled": AnyCodable(enabled),
            ]
        )
        snapshot = try AiPayloadCodec.decodeNested(AiSnapshot.self, key: "snapshot", from: response)
        onConfigChanged?()
    }

    func setApiKey(providerId: String, apiKey: String) async throws {
        let response = try await commandFacade.sendAICommand(
            .aiSetApiKey,
            payload: [
                "providerId": AnyCodable(providerId),
                "apiKey": AnyCodable(apiKey),
            ]
        )
        snapshot = try AiPayloadCodec.decodeNested(AiSnapshot.self, key: "snapshot", from: response)
        onConfigChanged?()
    }

    func clearApiKey(providerId: String) async throws {
        let response = try await commandFacade.sendAICommand(
            .aiClearApiKey,
            payload: ["providerId": AnyCodable(providerId)]
        )
        snapshot = try AiPayloadCodec.decodeNested(AiSnapshot.self, key: "snapshot", from: response)
        onConfigChanged?()
    }

    func revealApiKey(providerId: String) async throws -> String? {
        let response = try await commandFacade.sendAICommand(
            .aiRevealApiKey,
            payload: ["providerId": AnyCodable(providerId)]
        )
        guard response.ok else {
            throw BridgeClientError.commandFailed(
                response.errors.first?.message ?? "Failed to reveal API key",
                response: response
            )
        }
        guard let dict = response.data?.value as? [String: Any] else {
            return nil
        }
        return dict["apiKey"] as? String
    }

    func fetchProviderModels(providerId: String) async throws -> [String] {
        fetchingModelsProviderIds.insert(providerId)
        defer { fetchingModelsProviderIds.remove(providerId) }
        let response = try await commandFacade.sendAICommand(
            .aiFetchProviderModels,
            payload: ["providerId": AnyCodable(providerId)]
        )
        snapshot = try AiPayloadCodec.decodeNested(AiSnapshot.self, key: "snapshot", from: response)
        let dict = response.data?.value as? [String: Any]
        onConfigChanged?()
        return dict?["models"] as? [String] ?? []
    }

    func toggleProviderModel(providerId: String, modelId: String, enabled: Bool) async throws {
        let response = try await commandFacade.sendAICommand(
            .aiToggleProviderModel,
            payload: [
                "providerId": AnyCodable(providerId),
                "modelId": AnyCodable(modelId),
                "enabled": AnyCodable(enabled),
            ]
        )
        snapshot = try AiPayloadCodec.decodeNested(AiSnapshot.self, key: "snapshot", from: response)
        onConfigChanged?()
    }

    func addCustomModels(providerId: String, rawModels: String) async throws {
        let response = try await commandFacade.sendAICommand(
            .aiAddCustomModels,
            payload: [
                "providerId": AnyCodable(providerId),
                "models": AnyCodable(rawModels),
            ]
        )
        snapshot = try AiPayloadCodec.decodeNested(AiSnapshot.self, key: "snapshot", from: response)
        onConfigChanged?()
    }

    func selectAllModels(providerId: String) async throws {
        let response = try await commandFacade.sendAICommand(
            .aiSelectAllModels,
            payload: ["providerId": AnyCodable(providerId)]
        )
        snapshot = try AiPayloadCodec.decodeNested(AiSnapshot.self, key: "snapshot", from: response)
        onConfigChanged?()
    }

    func clearAllModels(providerId: String) async throws {
        let response = try await commandFacade.sendAICommand(
            .aiClearAllModels,
            payload: ["providerId": AnyCodable(providerId)]
        )
        snapshot = try AiPayloadCodec.decodeNested(AiSnapshot.self, key: "snapshot", from: response)
        onConfigChanged?()
    }

    func updateSettings(
        defaultModelId: String?? = nil,
        summaryModelId: String?? = nil,
        translationModelId: String?? = nil,
        tagsModelId: String?? = nil,
        targetLanguage: String?? = nil,
        autoDraftNotesOnImport: Bool? = nil,
        enableTagSuggestions: Bool? = nil
    ) async throws {
        var payload: [String: AnyCodable] = [:]
        if let defaultModelId { payload["defaultModelId"] = AnyCodable(defaultModelId ?? "") }
        if let summaryModelId { payload["summaryModelId"] = AnyCodable(summaryModelId ?? "") }
        if let translationModelId { payload["translationModelId"] = AnyCodable(translationModelId ?? "") }
        if let tagsModelId { payload["tagsModelId"] = AnyCodable(tagsModelId ?? "") }
        if let targetLanguage {
            let normalized = targetLanguage == AiTargetLanguageOption.followUI.rawValue ? "" : (targetLanguage ?? "")
            payload["targetLanguage"] = AnyCodable(normalized)
        }
        if let autoDraftNotesOnImport { payload["autoDraftNotesOnImport"] = AnyCodable(autoDraftNotesOnImport) }
        if let enableTagSuggestions { payload["enableTagSuggestions"] = AnyCodable(enableTagSuggestions) }

        let response = try await commandFacade.sendAICommand(.aiUpdateSettings, payload: payload)
        snapshot = try AiPayloadCodec.decodeNested(AiSnapshot.self, key: "snapshot", from: response)
        lastError = nil
        onConfigChanged?()
    }

    @discardableResult
    func testProviderConnection(providerId: String) async -> AiConnectionTestResult {
        testingConnectionProviderIds.insert(providerId)
        defer { testingConnectionProviderIds.remove(providerId) }
        do {
            let response = try await commandFacade.sendAICommand(
                .aiTestProviderConnection,
                payload: ["providerId": AnyCodable(providerId)]
            )
            let result = try AiPayloadCodec.decode(AiConnectionTestResult.self, from: response)
            connectionTestByProviderId[providerId] = result
            await loadSnapshot()
            onConfigChanged?()
            return result
        } catch {
            let fallback = AiConnectionTestResult(
                ok: false,
                latencyMs: 0,
                message: error.localizedDescription,
                status: "error",
                modelId: nil
            )
            connectionTestByProviderId[providerId] = fallback
            return fallback
        }
    }

    @discardableResult
    func testProviderModel(providerId: String, modelId: String) async -> AiConnectionTestResult {
        let key = "\(providerId)::\(modelId)"
        testingModelKeys.insert(key)
        defer { testingModelKeys.remove(key) }
        do {
            let response = try await commandFacade.sendAICommand(
                .aiTestProviderModel,
                payload: [
                    "providerId": AnyCodable(providerId),
                    "modelId": AnyCodable(modelId),
                ]
            )
            let result = try AiPayloadCodec.decode(AiConnectionTestResult.self, from: response)
            modelTestByKey[key] = result
            return result
        } catch {
            let fallback = AiConnectionTestResult(
                ok: false,
                latencyMs: 0,
                message: error.localizedDescription,
                status: "error",
                modelId: modelId
            )
            modelTestByKey[key] = fallback
            return fallback
        }
    }

    func draftSkillNote(
        sourceId: String,
        leafId: String,
        language: String,
        force: Bool = false
    ) async throws -> AiDraftNoteResult {
        let response = try await commandFacade.sendAICommand(
            .aiDraftSkillNote,
            payload: [
                "sourceId": AnyCodable(sourceId),
                "leafId": AnyCodable(leafId),
                "language": AnyCodable(language),
                "force": AnyCodable(force),
            ]
        )
        return try AiPayloadCodec.decode(AiDraftNoteResult.self, from: response)
    }

    func draftGroupNote(
        sourceId: String,
        language: String,
        force: Bool = false
    ) async throws -> AiDraftNoteResult {
        let response = try await commandFacade.sendAICommand(
            .aiDraftGroupNote,
            payload: [
                "sourceId": AnyCodable(sourceId),
                "language": AnyCodable(language),
                "force": AnyCodable(force),
            ]
        )
        return try AiPayloadCodec.decode(AiDraftNoteResult.self, from: response)
    }

    func fillMissingGroupNotes(
        sourceId: String,
        language: String
    ) async throws -> AiFillMissingNotesResult {
        let response = try await commandFacade.sendAICommand(
            .aiFillMissingGroupNotes,
            payload: [
                "sourceId": AnyCodable(sourceId),
                "language": AnyCodable(language),
            ]
        )
        return try AiPayloadCodec.decode(AiFillMissingNotesResult.self, from: response)
    }

    func translateDocument(
        sourceId: String,
        leafId: String?,
        relativePath: String?,
        content: String,
        targetLanguage: String,
        forceRetranslate: Bool = false
    ) async throws -> AiDocumentTranslationResult {
        var payload: [String: AnyCodable] = [
            "sourceId": AnyCodable(sourceId),
            "content": AnyCodable(content),
            "targetLanguage": AnyCodable(targetLanguage),
            "forceRetranslate": AnyCodable(forceRetranslate),
        ]
        if let leafId { payload["leafId"] = AnyCodable(leafId) }
        if let relativePath { payload["relativePath"] = AnyCodable(relativePath) }
        let response = try await commandFacade.sendAICommand(.aiTranslateDocument, payload: payload)
        return try AiPayloadCodec.decode(AiDocumentTranslationResult.self, from: response)
    }

    func suggestGroupTags(sourceId: String) async throws -> AiTagSuggestionsResult {
        let response = try await commandFacade.sendAICommand(
            .aiSuggestGroupTags,
            payload: ["sourceId": AnyCodable(sourceId)]
        )
        return try AiPayloadCodec.decode(AiTagSuggestionsResult.self, from: response)
    }
}
