import XCTest

@testable import SkillFlowDesktop

private final class StubDesktopAICommandFacade: DesktopAICommanding, @unchecked Sendable {
    struct RecordedCall {
        let command: BridgeCommand
        let payload: [String: Any]?
    }

    private let lock = NSLock()
    var recordedCalls: [RecordedCall] = []
    var presets: [AiProviderPreset]
    var providers: [AiProviderView]
    var settings: AiSettings
    var secretsByProviderId: [String: String]
    var fetchedModelsByProviderId: [String: [String]] = [:]
    var connectionResultByProviderId: [String: AiConnectionTestResult] = [:]
    var modelTestResultByKey: [String: AiConnectionTestResult] = [:]
    var failingCommands: Set<BridgeCommand> = []
    var failErrorMessage: String = "Simulated bridge failure"

    init(
        presets: [AiProviderPreset] = StubDesktopAICommandFacade.defaultPresets,
        providers: [AiProviderView] = [],
        settings: AiSettings = AiSettings(),
        secretsByProviderId: [String: String] = [:]
    ) {
        self.presets = presets
        self.providers = providers
        self.settings = settings
        self.secretsByProviderId = secretsByProviderId
    }

    static let defaultPresets: [AiProviderPreset] = [
        AiProviderPreset(
            id: "openai",
            name: "OpenAI",
            icon: "openai",
            kind: .vendor,
            sourceKind: .remoteApi,
            endpoint: "https://api.openai.com/v1",
            endpointPlaceholder: nil,
            note: "Official OpenAI API",
            website: "https://openai.com",
            keysUrl: "https://platform.openai.com/api-keys",
            noKey: false,
            noList: false,
            regionLabel: nil,
            regions: nil,
            models: ["gpt-4o-mini", "gpt-4o"]
        ),
        AiProviderPreset(
            id: "qwen",
            name: "Qwen",
            icon: "qwen-color",
            kind: .vendor,
            sourceKind: .remoteApi,
            endpoint: "https://dashscope.aliyuncs.com/compatible-mode/v1",
            endpointPlaceholder: nil,
            note: "Alibaba DashScope",
            website: "https://bailian.console.aliyun.com",
            keysUrl: "https://bailian.console.aliyun.com/?apiKey=1",
            noKey: false,
            noList: false,
            regionLabel: "Region",
            regions: [
                AiProviderRegion(
                    id: "cn",
                    name: "China",
                    endpoint: "https://dashscope.aliyuncs.com/compatible-mode/v1",
                    lists: true,
                    website: "https://bailian.console.aliyun.com",
                    keysUrl: nil,
                    models: ["qwen-plus"]
                ),
                AiProviderRegion(
                    id: "intl",
                    name: "International",
                    endpoint: "https://dashscope-intl.aliyuncs.com/compatible-mode/v1",
                    lists: true,
                    website: "https://modelstudio.console.alibabacloud.com",
                    keysUrl: nil,
                    models: ["qwen-plus"]
                ),
            ],
            models: ["qwen-plus"]
        ),
        AiProviderPreset(
            id: "ollama",
            name: "Ollama",
            icon: "ollama",
            kind: .local,
            sourceKind: .localService,
            endpoint: "http://127.0.0.1:11434/v1",
            endpointPlaceholder: nil,
            note: "Local Ollama server",
            website: "https://ollama.com",
            keysUrl: nil,
            noKey: true,
            noList: false,
            regionLabel: nil,
            regions: nil,
            models: ["qwen3:8b"]
        ),
    ]

    func sendAICommand(_ command: BridgeCommand, payload: [String: AnyCodable]?) async throws -> BridgeResponse {
        try sendAICommandSync(command, payload: payload)
    }

    private func sendAICommandSync(_ command: BridgeCommand, payload: [String: AnyCodable]?) throws -> BridgeResponse {
        try lock.withLock {
            let rawPayload = payload?.mapValues(\.value)
            recordedCalls.append(RecordedCall(command: command, payload: rawPayload))

            if failingCommands.contains(command) {
                return BridgeResponse(
                    protocolVersion: "1.0",
                    requestId: "req-fail",
                    command: command,
                    ok: false,
                    data: nil,
                    warnings: [],
                    errors: [BridgeIssue(code: "AI_ERROR", message: failErrorMessage)]
                )
            }

            return try dispatchCommand(command, rawPayload: rawPayload)
        }
    }

    private func dispatchCommand(_ command: BridgeCommand, rawPayload: [String: Any]?) throws -> BridgeResponse {
        switch command {
        case .aiGetSnapshot:
            return try makeOKResponse(command: command, object: currentSnapshot())

        case .aiUpsertProvider:
            let provider = handleUpsertProvider(rawPayload ?? [:])
            let dict: [String: Any] = [
                "provider": try encodeToJSONObject(provider),
                "snapshot": try encodeToJSONObject(currentSnapshot()),
            ]
            return BridgeResponse(
                protocolVersion: "1.0",
                requestId: "req-upsert",
                command: command,
                ok: true,
                data: AnyCodable(dict),
                warnings: [],
                errors: []
            )

        case .aiDeleteProvider:
            let providerId = rawPayload?["providerId"] as? String ?? ""
            providers.removeAll { $0.id == providerId }
            secretsByProviderId.removeValue(forKey: providerId)
            return try makeSnapshotNestedResponse(command: command)

        case .aiSetProviderRegion:
            let providerId = rawPayload?["providerId"] as? String ?? ""
            let regionId = rawPayload?["regionId"] as? String ?? ""
            if let index = providers.firstIndex(where: { $0.id == providerId }) {
                let current = providers[index]
                let preset = presets.first(where: { $0.id == current.presetId })
                let region = preset?.regions?.first(where: { $0.id == regionId })
                providers[index] = rebuildProvider(
                    current,
                    regionId: regionId,
                    endpoint: region?.endpoint ?? current.endpoint
                )
            }
            return try makeSnapshotNestedResponse(command: command)

        case .aiToggleProvider:
            let providerId = rawPayload?["providerId"] as? String ?? ""
            let enabled = rawPayload?["enabled"] as? Bool ?? true
            if let index = providers.firstIndex(where: { $0.id == providerId }) {
                providers[index] = rebuildProvider(providers[index], enabled: enabled)
            }
            return try makeSnapshotNestedResponse(command: command)

        case .aiSetApiKey:
            let providerId = rawPayload?["providerId"] as? String ?? ""
            let apiKey = rawPayload?["apiKey"] as? String ?? ""
            secretsByProviderId[providerId] = apiKey
            if let index = providers.firstIndex(where: { $0.id == providerId }) {
                providers[index] = rebuildProvider(providers[index])
            }
            return try makeSnapshotNestedResponse(command: command)

        case .aiClearApiKey:
            let providerId = rawPayload?["providerId"] as? String ?? ""
            secretsByProviderId.removeValue(forKey: providerId)
            if let index = providers.firstIndex(where: { $0.id == providerId }) {
                providers[index] = rebuildProvider(providers[index])
            }
            return try makeSnapshotNestedResponse(command: command)

        case .aiRevealApiKey:
            let providerId = rawPayload?["providerId"] as? String ?? ""
            var data: [String: Any] = [:]
            if let secret = secretsByProviderId[providerId] {
                data["apiKey"] = secret
            }
            return BridgeResponse(
                protocolVersion: "1.0",
                requestId: "req-reveal",
                command: command,
                ok: true,
                data: AnyCodable(data),
                warnings: [],
                errors: []
            )

        case .aiFetchProviderModels:
            let providerId = rawPayload?["providerId"] as? String ?? ""
            let fetched = fetchedModelsByProviderId[providerId] ?? []
            if let index = providers.firstIndex(where: { $0.id == providerId }) {
                let current = providers[index]
                let updatedCatalog = AiModelCatalog(
                    providerId: providerId,
                    availableModels: fetched,
                    enabledModels: current.catalog.enabledModels,
                    customModels: current.catalog.customModels,
                    lastFetchedAt: "2026-12-28T03:00:00Z"
                )
                providers[index] = rebuildProvider(current, catalog: updatedCatalog)
            }
            let dict: [String: Any] = [
                "models": fetched,
                "snapshot": try encodeToJSONObject(currentSnapshot()),
            ]
            return BridgeResponse(
                protocolVersion: "1.0",
                requestId: "req-fetch",
                command: command,
                ok: true,
                data: AnyCodable(dict),
                warnings: [],
                errors: []
            )

        case .aiToggleProviderModel:
            let providerId = rawPayload?["providerId"] as? String ?? ""
            let modelId = rawPayload?["modelId"] as? String ?? ""
            let enabled = rawPayload?["enabled"] as? Bool ?? true
            if let index = providers.firstIndex(where: { $0.id == providerId }) {
                let current = providers[index]
                var nextEnabled = current.catalog.enabledModels
                if enabled {
                    if !nextEnabled.contains(modelId) { nextEnabled.append(modelId) }
                } else {
                    nextEnabled.removeAll { $0 == modelId }
                }
                let updatedCatalog = AiModelCatalog(
                    providerId: providerId,
                    availableModels: current.catalog.availableModels,
                    enabledModels: nextEnabled,
                    customModels: current.catalog.customModels,
                    lastFetchedAt: current.catalog.lastFetchedAt
                )
                providers[index] = rebuildProvider(current, catalog: updatedCatalog)
                ensureDefaultModelIfUnset(providerId: providerId, enabledModels: nextEnabled)
            }
            return try makeSnapshotNestedResponse(command: command)

        case .aiAddCustomModels:
            let providerId = rawPayload?["providerId"] as? String ?? ""
            let rawModels = rawPayload?["models"] as? String ?? ""
            let parsed = rawModels
                .split(whereSeparator: { $0 == "," || $0 == "\n" })
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if let index = providers.firstIndex(where: { $0.id == providerId }) {
                let current = providers[index]
                var custom = current.catalog.customModels
                var enabled = current.catalog.enabledModels
                for model in parsed {
                    if !custom.contains(model) { custom.append(model) }
                    if !enabled.contains(model) { enabled.append(model) }
                }
                let updatedCatalog = AiModelCatalog(
                    providerId: providerId,
                    availableModels: current.catalog.availableModels,
                    enabledModels: enabled,
                    customModels: custom,
                    lastFetchedAt: current.catalog.lastFetchedAt
                )
                providers[index] = rebuildProvider(current, catalog: updatedCatalog)
                ensureDefaultModelIfUnset(providerId: providerId, enabledModels: enabled)
            }
            return try makeSnapshotNestedResponse(command: command)

        case .aiSelectAllModels:
            let providerId = rawPayload?["providerId"] as? String ?? ""
            if let index = providers.firstIndex(where: { $0.id == providerId }) {
                let current = providers[index]
                let allModels = current.allKnownModels
                let updatedCatalog = AiModelCatalog(
                    providerId: providerId,
                    availableModels: current.catalog.availableModels,
                    enabledModels: allModels,
                    customModels: current.catalog.customModels,
                    lastFetchedAt: current.catalog.lastFetchedAt
                )
                providers[index] = rebuildProvider(current, catalog: updatedCatalog)
            }
            return try makeSnapshotNestedResponse(command: command)

        case .aiClearAllModels:
            let providerId = rawPayload?["providerId"] as? String ?? ""
            if let index = providers.firstIndex(where: { $0.id == providerId }) {
                let current = providers[index]
                let updatedCatalog = AiModelCatalog(
                    providerId: providerId,
                    availableModels: current.catalog.availableModels,
                    enabledModels: [],
                    customModels: current.catalog.customModels,
                    lastFetchedAt: current.catalog.lastFetchedAt
                )
                providers[index] = rebuildProvider(current, catalog: updatedCatalog)
            }
            return try makeSnapshotNestedResponse(command: command)

        case .aiUpdateSettings:
            if let value = rawPayload?["defaultModelId"] as? String {
                settings.featureBindings.defaultModelId = value.isEmpty ? nil : value
            }
            if let value = rawPayload?["summaryModelId"] as? String {
                settings.featureBindings.summaryModelId = value.isEmpty ? nil : value
            }
            if let value = rawPayload?["translationModelId"] as? String {
                settings.featureBindings.translationModelId = value.isEmpty ? nil : value
            }
            if let value = rawPayload?["tagsModelId"] as? String {
                settings.featureBindings.tagsModelId = value.isEmpty ? nil : value
            }
            if let value = rawPayload?["targetLanguage"] as? String {
                settings.targetLanguage = value.isEmpty ? nil : value
            }
            if let value = rawPayload?["autoDraftNotesOnImport"] as? Bool {
                settings.autoDraftNotesOnImport = value
            }
            if let value = rawPayload?["enableTagSuggestions"] as? Bool {
                settings.enableTagSuggestions = value
            }
            return try makeSnapshotNestedResponse(command: command)

        case .aiTestProviderConnection:
            let providerId = rawPayload?["providerId"] as? String ?? ""
            let result = connectionResultByProviderId[providerId] ?? AiConnectionTestResult(
                ok: true,
                latencyMs: 92,
                message: "Connected",
                status: "connected",
                modelId: nil
            )
            if result.ok, let index = providers.firstIndex(where: { $0.id == providerId }) {
                providers[index] = rebuildProvider(providers[index], statusOverride: .connected)
            }
            return try makeOKResponse(command: command, object: result)

        case .aiTestProviderModel:
            let providerId = rawPayload?["providerId"] as? String ?? ""
            let modelId = rawPayload?["modelId"] as? String ?? ""
            let key = "\(providerId)::\(modelId)"
            let result = modelTestResultByKey[key] ?? AiConnectionTestResult(
                ok: true,
                latencyMs: 145,
                message: "OK",
                status: "connected",
                modelId: modelId
            )
            return try makeOKResponse(command: command, object: result)

        default:
            return BridgeResponse(
                protocolVersion: "1.0",
                requestId: "req-unhandled",
                command: command,
                ok: false,
                data: nil,
                warnings: [],
                errors: [BridgeIssue(code: "UNHANDLED", message: "Unhandled command \(command.rawValue)")]
            )
        }
    }

    private func handleUpsertProvider(_ payload: [String: Any]) -> AiProviderView {
        let explicitId = payload["id"] as? String
        if let explicitId, let index = providers.firstIndex(where: { $0.id == explicitId }) {
            let current = providers[index]
            if let apiKey = payload["apiKey"] as? String, !apiKey.isEmpty {
                secretsByProviderId[explicitId] = apiKey
            }
            let updated = rebuildProvider(
                current,
                name: payload["name"] as? String ?? current.name,
                regionId: payload["regionId"] as? String ?? current.regionId,
                endpoint: payload["endpoint"] as? String ?? current.endpoint,
                enabled: payload["enabled"] as? Bool ?? current.enabled
            )
            providers[index] = updated
            return updated
        }

        let presetId = payload["presetId"] as? String
        let preset = presetId.flatMap { id in presets.first(where: { $0.id == id }) }
        let id = explicitId ?? preset?.id ?? "custom-\(providers.count + 1)"
        let regionId = payload["regionId"] as? String ?? preset?.regions?.first?.id
        let activeRegion = preset?.regions?.first(where: { $0.id == regionId })
        let name = payload["name"] as? String ?? preset?.name ?? "Custom Provider"
        let kind: AiProviderKind = {
            if let rawKind = payload["kind"] as? String, let parsed = AiProviderKind(rawValue: rawKind) {
                return parsed
            }
            return preset?.sourceKind ?? .remoteApi
        }()
        let endpoint = payload["endpoint"] as? String ?? activeRegion?.endpoint ?? preset?.endpoint ?? ""
        let noKey = (payload["noKey"] as? Bool) ?? preset?.noKey ?? (kind == .localService)
        if let apiKey = payload["apiKey"] as? String, !apiKey.isEmpty {
            secretsByProviderId[id] = apiKey
        }
        let defaultModels = (payload["enabledModels"] as? [String]) ?? activeRegion?.models ?? preset?.models ?? []
        let catalog = AiModelCatalog(
            providerId: id,
            availableModels: defaultModels,
            enabledModels: defaultModels,
            customModels: [],
            lastFetchedAt: nil
        )
        let provider = buildProvider(
            id: id,
            name: name,
            kind: kind,
            presetId: presetId,
            regionId: regionId,
            icon: (payload["icon"] as? String) ?? preset?.icon,
            endpoint: endpoint,
            enabled: (payload["enabled"] as? Bool) ?? true,
            noKey: noKey,
            noList: preset?.noList,
            catalog: catalog,
            statusOverride: nil
        )
        providers.append(provider)
        ensureDefaultModelIfUnset(providerId: id, enabledModels: defaultModels)
        return provider
    }

    private func rebuildProvider(
        _ provider: AiProviderView,
        name: String? = nil,
        regionId: String? = nil,
        endpoint: String? = nil,
        enabled: Bool? = nil,
        catalog: AiModelCatalog? = nil,
        statusOverride: AiProviderStatus? = nil
    ) -> AiProviderView {
        buildProvider(
            id: provider.id,
            name: name ?? provider.name,
            kind: provider.kind,
            presetId: provider.presetId,
            regionId: regionId ?? provider.regionId,
            icon: provider.icon,
            endpoint: endpoint ?? provider.endpoint,
            enabled: enabled ?? provider.enabled,
            noKey: provider.noKey,
            noList: provider.noList,
            catalog: catalog ?? provider.catalog,
            statusOverride: statusOverride
        )
    }

    private func buildProvider(
        id: String,
        name: String,
        kind: AiProviderKind,
        presetId: String?,
        regionId: String?,
        icon: String?,
        endpoint: String,
        enabled: Bool,
        noKey: Bool?,
        noList: Bool?,
        catalog: AiModelCatalog,
        statusOverride: AiProviderStatus?
    ) -> AiProviderView {
        let secret = secretsByProviderId[id]
        let hasKey = !(secret?.isEmpty ?? true)
        let hint = secret.map(Self.maskSecret)
        let isLocal = kind == .localService || noKey == true
        let status: AiProviderStatus = {
            if let statusOverride { return statusOverride }
            if !enabled { return .unavailable }
            if !isLocal && !hasKey { return .needsConfig }
            return .available
        }()
        return AiProviderView(
            id: id,
            name: name,
            kind: kind,
            presetId: presetId,
            regionId: regionId,
            icon: icon,
            endpoint: endpoint,
            enabled: enabled,
            noKey: noKey,
            noList: noList,
            createdAt: "2026-12-28T00:00:00Z",
            updatedAt: "2026-12-28T00:00:00Z",
            status: status,
            apiKeyConfigured: hasKey,
            apiKeyHint: hint,
            catalog: catalog
        )
    }

    private func ensureDefaultModelIfUnset(providerId: String, enabledModels: [String]) {
        guard settings.featureBindings.defaultModelId == nil, let first = enabledModels.first else {
            return
        }
        settings.featureBindings.defaultModelId = "\(providerId)::\(first)"
    }

    private func currentSnapshot() -> AiSnapshot {
        let hasWorking = providers.contains { provider in
            provider.enabled
                && (provider.status == .available || provider.status == .connected)
                && !provider.catalog.enabledModels.isEmpty
        }
        return AiSnapshot(
            schemaVersion: 1,
            providers: providers,
            settings: settings,
            presets: presets,
            hasWorkingProvider: hasWorking,
            updatedAt: "2026-12-28T03:00:00Z"
        )
    }

    private func makeSnapshotNestedResponse(command: BridgeCommand) throws -> BridgeResponse {
        let dict: [String: Any] = [
            "snapshot": try encodeToJSONObject(currentSnapshot()),
        ]
        return BridgeResponse(
            protocolVersion: "1.0",
            requestId: "req-\(command.rawValue)",
            command: command,
            ok: true,
            data: AnyCodable(dict),
            warnings: [],
            errors: []
        )
    }

    private func makeOKResponse<T: Encodable>(command: BridgeCommand, object: T) throws -> BridgeResponse {
        BridgeResponse(
            protocolVersion: "1.0",
            requestId: "req-\(command.rawValue)",
            command: command,
            ok: true,
            data: AnyCodable(try encodeToJSONObject(object)),
            warnings: [],
            errors: []
        )
    }

    private func encodeToJSONObject<T: Encodable>(_ value: T) throws -> Any {
        let data = try JSONEncoder().encode(value)
        return try JSONSerialization.jsonObject(with: data)
    }

    private static func maskSecret(_ secret: String) -> String {
        guard secret.count > 8 else { return "••••" }
        return "\(secret.prefix(5))…\(secret.suffix(4))"
    }
}

@MainActor
final class AIModelsSettingsTests: XCTestCase {
    func testLoadSnapshotSurfacesNeedsConfigOnSyncedKeylessRemoteProvider() async {
        let syncedRemote = AiProviderView(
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
            status: .needsConfig,
            apiKeyConfigured: false,
            apiKeyHint: nil,
            catalog: AiModelCatalog(
                providerId: "openai",
                availableModels: ["gpt-4o-mini", "gpt-4o"],
                enabledModels: ["gpt-4o-mini"],
                customModels: []
            )
        )
        let localOllama = AiProviderView(
            id: "ollama",
            name: "Ollama",
            kind: .localService,
            presetId: "ollama",
            regionId: nil,
            icon: "ollama",
            endpoint: "http://127.0.0.1:11434/v1",
            enabled: true,
            noKey: true,
            noList: false,
            createdAt: nil,
            updatedAt: nil,
            status: .available,
            apiKeyConfigured: false,
            apiKeyHint: nil,
            catalog: AiModelCatalog(
                providerId: "ollama",
                availableModels: ["qwen3:8b"],
                enabledModels: ["qwen3:8b"],
                customModels: []
            )
        )

        let stub = StubDesktopAICommandFacade(providers: [syncedRemote, localOllama])
        let viewModel = AIModelsViewModel(commandFacade: stub)

        await viewModel.loadSnapshot()

        XCTAssertNil(viewModel.lastError)
        XCTAssertTrue(viewModel.hasWorkingProvider)
        XCTAssertEqual(viewModel.snapshot.providers.count, 2)

        let options = viewModel.snapshot.enabledModelOptions
        XCTAssertEqual(options.map(\.ref), ["openai::gpt-4o-mini", "ollama::qwen3:8b"])
        XCTAssertEqual(options.first?.displayLabel, "OpenAI / gpt-4o-mini")
        XCTAssertEqual(options.first?.needsApiKey, true)
        XCTAssertEqual(options.last?.needsApiKey, false)
    }

    func testProviderUpsertPresetAndCustomRegionSwitchToggleAndDelete() async throws {
        let stub = StubDesktopAICommandFacade()
        var changeNotifications = 0
        let viewModel = AIModelsViewModel(
            commandFacade: stub,
            onConfigChanged: { changeNotifications += 1 }
        )
        await viewModel.loadSnapshot()

        // 1. Add preset with region + API key
        let qwen = try await viewModel.upsertProvider(
            presetId: "qwen",
            regionId: "cn",
            apiKey: "sk-qwen-1234567890"
        )
        XCTAssertEqual(qwen.id, "qwen")
        XCTAssertEqual(qwen.regionId, "cn")
        XCTAssertEqual(qwen.endpoint, "https://dashscope.aliyuncs.com/compatible-mode/v1")
        XCTAssertTrue(qwen.apiKeyConfigured)
        XCTAssertEqual(viewModel.snapshot.settings.featureBindings.defaultModelId, "qwen::qwen-plus")

        // 2. Switch region immediately updates endpoint
        try await viewModel.setProviderRegion(providerId: "qwen", regionId: "intl")
        let updatedQwen = try XCTUnwrap(viewModel.snapshot.providers.first(where: { $0.id == "qwen" }))
        XCTAssertEqual(updatedQwen.regionId, "intl")
        XCTAssertEqual(updatedQwen.endpoint, "https://dashscope-intl.aliyuncs.com/compatible-mode/v1")

        // 3. Add custom local provider
        let custom = try await viewModel.upsertProvider(
            name: "Private Proxy",
            kind: .localService,
            endpoint: "http://127.0.0.1:8080/v1",
            noKey: true
        )
        XCTAssertEqual(custom.name, "Private Proxy")
        XCTAssertTrue(custom.isLocalService)
        XCTAssertEqual(custom.status, .available)

        // 4. Toggle provider off
        try await viewModel.toggleProvider(providerId: custom.id, enabled: false)
        let disabledCustom = try XCTUnwrap(viewModel.snapshot.providers.first(where: { $0.id == custom.id }))
        XCTAssertFalse(disabledCustom.enabled)
        XCTAssertEqual(disabledCustom.status, .unavailable)

        // 5. Delete provider removes it from snapshot
        try await viewModel.deleteProvider(providerId: custom.id)
        XCTAssertFalse(viewModel.snapshot.providers.contains(where: { $0.id == custom.id }))
        XCTAssertGreaterThanOrEqual(changeNotifications, 5)
    }

    func testApiKeySetRevealAndClearLifecycle() async throws {
        let stub = StubDesktopAICommandFacade()
        let viewModel = AIModelsViewModel(commandFacade: stub)
        await viewModel.loadSnapshot()

        let provider = try await viewModel.upsertProvider(presetId: "openai")
        XCTAssertFalse(provider.apiKeyConfigured)
        XCTAssertEqual(provider.status, .needsConfig)

        try await viewModel.setApiKey(providerId: provider.id, apiKey: "sk-proj-supersecret9999")
        let configured = try XCTUnwrap(viewModel.snapshot.providers.first(where: { $0.id == provider.id }))
        XCTAssertTrue(configured.apiKeyConfigured)
        XCTAssertEqual(configured.apiKeyHint, "sk-pr…9999")
        XCTAssertEqual(configured.status, .available)

        let revealed = try await viewModel.revealApiKey(providerId: provider.id)
        XCTAssertEqual(revealed, "sk-proj-supersecret9999")

        try await viewModel.clearApiKey(providerId: provider.id)
        let cleared = try XCTUnwrap(viewModel.snapshot.providers.first(where: { $0.id == provider.id }))
        XCTAssertFalse(cleared.apiKeyConfigured)
        XCTAssertNil(cleared.apiKeyHint)
        XCTAssertEqual(cleared.status, .needsConfig)
    }

    func testModelCatalogFetchToggleCommaSeparatedCustomAddSelectAllAndClearAll() async throws {
        let stub = StubDesktopAICommandFacade()
        stub.fetchedModelsByProviderId["openai"] = ["gpt-4.1", "gpt-4.1-mini", "o4-mini"]
        let viewModel = AIModelsViewModel(commandFacade: stub)
        await viewModel.loadSnapshot()

        let provider = try await viewModel.upsertProvider(presetId: "openai", apiKey: "sk-test-12345678")

        // Fetch available models
        let fetched = try await viewModel.fetchProviderModels(providerId: provider.id)
        XCTAssertEqual(fetched, ["gpt-4.1", "gpt-4.1-mini", "o4-mini"])
        XCTAssertFalse(viewModel.fetchingModelsProviderIds.contains(provider.id))

        // Toggle single model on & off
        try await viewModel.toggleProviderModel(providerId: provider.id, modelId: "o4-mini", enabled: true)
        var current = try XCTUnwrap(viewModel.snapshot.providers.first(where: { $0.id == provider.id }))
        XCTAssertTrue(current.catalog.enabledModels.contains("o4-mini"))

        try await viewModel.toggleProviderModel(providerId: provider.id, modelId: "o4-mini", enabled: false)
        current = try XCTUnwrap(viewModel.snapshot.providers.first(where: { $0.id == provider.id }))
        XCTAssertFalse(current.catalog.enabledModels.contains("o4-mini"))

        // Comma-separated custom models
        try await viewModel.addCustomModels(providerId: provider.id, rawModels: "custom-a, custom-b")
        current = try XCTUnwrap(viewModel.snapshot.providers.first(where: { $0.id == provider.id }))
        XCTAssertTrue(current.catalog.customModels.contains("custom-a"))
        XCTAssertTrue(current.catalog.customModels.contains("custom-b"))
        XCTAssertTrue(current.catalog.enabledModels.contains("custom-a"))
        XCTAssertTrue(current.catalog.enabledModels.contains("custom-b"))

        // Select all enables every known model
        try await viewModel.selectAllModels(providerId: provider.id)
        current = try XCTUnwrap(viewModel.snapshot.providers.first(where: { $0.id == provider.id }))
        XCTAssertEqual(Set(current.catalog.enabledModels), Set(current.allKnownModels))

        // Clear all disables every model
        try await viewModel.clearAllModels(providerId: provider.id)
        current = try XCTUnwrap(viewModel.snapshot.providers.first(where: { $0.id == provider.id }))
        XCTAssertTrue(current.catalog.enabledModels.isEmpty)
    }

    func testConnectionAndModelTestsRecordSuccessAndErrorFallback() async throws {
        let stub = StubDesktopAICommandFacade()
        stub.connectionResultByProviderId["openai"] = AiConnectionTestResult(
            ok: true,
            latencyMs: 84,
            message: "Connected",
            status: "connected",
            modelId: nil
        )
        stub.modelTestResultByKey["openai::gpt-4o-mini"] = AiConnectionTestResult(
            ok: true,
            latencyMs: 132,
            message: "Model responded",
            status: "connected",
            modelId: "gpt-4o-mini"
        )
        let viewModel = AIModelsViewModel(commandFacade: stub)
        await viewModel.loadSnapshot()
        let provider = try await viewModel.upsertProvider(presetId: "openai", apiKey: "sk-test-99999999")

        let connSuccess = await viewModel.testProviderConnection(providerId: provider.id)
        XCTAssertTrue(connSuccess.ok)
        XCTAssertEqual(connSuccess.latencyMs, 84)
        XCTAssertEqual(viewModel.connectionTestByProviderId[provider.id], connSuccess)
        XCTAssertEqual(viewModel.snapshot.providers.first(where: { $0.id == provider.id })?.status, .connected)

        let modelSuccess = await viewModel.testProviderModel(providerId: provider.id, modelId: "gpt-4o-mini")
        XCTAssertTrue(modelSuccess.ok)
        XCTAssertEqual(modelSuccess.latencyMs, 132)
        XCTAssertEqual(viewModel.modelTestByKey["openai::gpt-4o-mini"], modelSuccess)

        // Error fallback when bridge fails
        stub.failingCommands = [.aiTestProviderConnection, .aiTestProviderModel]
        stub.failErrorMessage = "HTTP 401 Unauthorized"

        let connFail = await viewModel.testProviderConnection(providerId: provider.id)
        XCTAssertFalse(connFail.ok)
        XCTAssertEqual(connFail.status, "error")
        XCTAssertTrue(connFail.message.contains("401"))
        XCTAssertFalse(viewModel.testingConnectionProviderIds.contains(provider.id))

        let modelFail = await viewModel.testProviderModel(providerId: provider.id, modelId: "gpt-4o-mini")
        XCTAssertFalse(modelFail.ok)
        XCTAssertEqual(modelFail.modelId, "gpt-4o-mini")
        XCTAssertTrue(modelFail.message.contains("401"))
        XCTAssertFalse(viewModel.testingModelKeys.contains("openai::gpt-4o-mini"))
    }

    func testFeatureBindingsAndResolvedTargetLanguage() async throws {
        let stub = StubDesktopAICommandFacade()
        let viewModel = AIModelsViewModel(commandFacade: stub)
        await viewModel.loadSnapshot()
        _ = try await viewModel.upsertProvider(presetId: "openai", apiKey: "sk-test-12345678")

        // Default is follow-ui
        XCTAssertEqual(viewModel.targetLanguageSettingValue, AiTargetLanguageOption.followUI.rawValue)
        XCTAssertEqual(viewModel.resolvedTargetLanguage(for: .en), "en")
        XCTAssertEqual(viewModel.resolvedTargetLanguage(for: .zhHans), "zh-Hans")
        XCTAssertEqual(viewModel.resolvedTargetLanguage(for: .ja), "ja")

        // Explicit zh-Hans override on English UI
        try await viewModel.updateSettings(
            defaultModelId: .some("openai::gpt-4o-mini"),
            summaryModelId: .some("openai::gpt-4o"),
            translationModelId: .some("openai::gpt-4o"),
            tagsModelId: .some(nil),
            targetLanguage: .some(AiTargetLanguageOption.zhHans.rawValue),
            autoDraftNotesOnImport: true,
            enableTagSuggestions: true
        )

        XCTAssertEqual(viewModel.targetLanguageSettingValue, "zh-Hans")
        XCTAssertEqual(viewModel.resolvedTargetLanguage(for: .en), "zh-Hans")
        XCTAssertEqual(viewModel.snapshot.settings.featureBindings.defaultModelId, "openai::gpt-4o-mini")
        XCTAssertEqual(viewModel.snapshot.settings.featureBindings.summaryModelId, "openai::gpt-4o")
        XCTAssertEqual(viewModel.snapshot.settings.featureBindings.translationModelId, "openai::gpt-4o")
        XCTAssertNil(viewModel.snapshot.settings.featureBindings.tagsModelId)
        XCTAssertTrue(viewModel.autoDraftNotesOnImport)
        XCTAssertTrue(viewModel.enableTagSuggestions)

        // Switching back to follow-ui clears explicit target language
        try await viewModel.updateSettings(
            summaryModelId: .some(nil),
            targetLanguage: .some(AiTargetLanguageOption.followUI.rawValue),
            autoDraftNotesOnImport: false,
            enableTagSuggestions: false
        )
        XCTAssertNil(viewModel.snapshot.settings.targetLanguage)
        XCTAssertEqual(viewModel.targetLanguageSettingValue, "follow-ui")
        XCTAssertEqual(viewModel.resolvedTargetLanguage(for: .en), "en")
        XCTAssertNil(viewModel.snapshot.settings.featureBindings.summaryModelId)
        XCTAssertFalse(viewModel.autoDraftNotesOnImport)
        XCTAssertFalse(viewModel.enableTagSuggestions)
    }

    func testPerModelProbeSupportsAnySpecificEnabledModel() async throws {
        let stub = StubDesktopAICommandFacade()
        stub.modelTestResultByKey["openai::gpt-4o"] = AiConnectionTestResult(
            ok: true,
            latencyMs: 210,
            message: "gpt-4o ready",
            status: "connected",
            modelId: "gpt-4o"
        )
        let viewModel = AIModelsViewModel(commandFacade: stub)
        await viewModel.loadSnapshot()
        let provider = try await viewModel.upsertProvider(presetId: "openai", apiKey: "sk-test-per-model")

        let secondModelResult = await viewModel.testProviderModel(providerId: provider.id, modelId: "gpt-4o")
        XCTAssertTrue(secondModelResult.ok)
        XCTAssertEqual(secondModelResult.modelId, "gpt-4o")
        XCTAssertEqual(secondModelResult.latencyMs, 210)
        XCTAssertEqual(viewModel.modelTestByKey["openai::gpt-4o"], secondModelResult)
        XCTAssertNil(viewModel.modelTestByKey["openai::gpt-4o-mini"])
    }

    func testAuthorityStateWatcherDetectsAIJsonExternalModification() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("skillflow-ai-watcher-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let aiURL = root.appendingPathComponent("ai.json")
        try Data("{\"schemaVersion\":1,\"providers\":[]}".utf8).write(to: aiURL)

        let watcher = AuthorityStateWatcher(stateRootURL: root)
        watcher.recordCurrentFingerprint()
        XCTAssertFalse(watcher.hasExternalChange())

        try Data("{\"schemaVersion\":1,\"providers\":[{\"id\":\"openai\"}]}".utf8).write(to: aiURL, options: .atomic)
        XCTAssertTrue(watcher.hasExternalChange())

        watcher.recordCurrentFingerprint()
        XCTAssertFalse(watcher.hasExternalChange())
    }

    func testSettingsViewModelDirectAIModelsSheetTriggerDefaultsFalse() {
        let state = DesktopAppState()
        let settingsViewModel = SettingsViewModel(state: state)
        XCTAssertFalse(settingsViewModel.shouldPresentAIModelsSheet)
        settingsViewModel.shouldPresentAIModelsSheet = true
        XCTAssertTrue(settingsViewModel.shouldPresentAIModelsSheet)
    }
}
