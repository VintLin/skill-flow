import Foundation

enum AiProviderKind: String, Codable, Sendable, Equatable {
    case remoteApi = "remote-api"
    case localService = "local-service"
}

enum AiProviderPresetKind: String, Codable, Sendable, Equatable {
    case vendor
    case relay
    case local
}

enum AiProviderStatus: String, Codable, Sendable, Equatable {
    case available
    case needsConfig = "needs-config"
    case connected
    case error
    case unavailable
}

struct AiProviderRegion: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let endpoint: String
    let lists: Bool?
    let website: String?
    let keysUrl: String?
    let models: [String]?
}

struct AiProviderPreset: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let icon: String
    let kind: AiProviderPresetKind
    let sourceKind: AiProviderKind
    let endpoint: String
    let endpointPlaceholder: String?
    let note: String?
    let website: String?
    let keysUrl: String?
    let noKey: Bool?
    let noList: Bool?
    let regionLabel: String?
    let regions: [AiProviderRegion]?
    let models: [String]?
}

struct AiModelCatalog: Codable, Equatable, Sendable {
    let providerId: String
    let availableModels: [String]
    let enabledModels: [String]
    let customModels: [String]
    let lastFetchedAt: String?

    init(
        providerId: String,
        availableModels: [String] = [],
        enabledModels: [String] = [],
        customModels: [String] = [],
        lastFetchedAt: String? = nil
    ) {
        self.providerId = providerId
        self.availableModels = availableModels
        self.enabledModels = enabledModels
        self.customModels = customModels
        self.lastFetchedAt = lastFetchedAt
    }

    private enum CodingKeys: String, CodingKey {
        case providerId, availableModels, enabledModels, customModels, lastFetchedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        providerId = try container.decode(String.self, forKey: .providerId)
        availableModels = try container.decodeIfPresent([String].self, forKey: .availableModels) ?? []
        enabledModels = try container.decodeIfPresent([String].self, forKey: .enabledModels) ?? []
        customModels = try container.decodeIfPresent([String].self, forKey: .customModels) ?? []
        lastFetchedAt = try container.decodeIfPresent(String.self, forKey: .lastFetchedAt)
    }
}

struct AiProviderView: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let kind: AiProviderKind
    let presetId: String?
    let regionId: String?
    let icon: String?
    let endpoint: String
    let enabled: Bool
    let noKey: Bool?
    let noList: Bool?
    let createdAt: String?
    let updatedAt: String?
    let status: AiProviderStatus
    let apiKeyConfigured: Bool
    let apiKeyHint: String?
    let catalog: AiModelCatalog

    var isLocalService: Bool {
        kind == .localService || noKey == true
    }

    var allKnownModels: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for model in catalog.enabledModels + catalog.customModels + catalog.availableModels {
            if seen.insert(model).inserted {
                result.append(model)
            }
        }
        return result
    }
}

struct AiFeatureBindings: Codable, Equatable, Sendable {
    var defaultModelId: String?
    var summaryModelId: String?
    var translationModelId: String?
    var tagsModelId: String?

    init(
        defaultModelId: String? = nil,
        summaryModelId: String? = nil,
        translationModelId: String? = nil,
        tagsModelId: String? = nil
    ) {
        self.defaultModelId = defaultModelId
        self.summaryModelId = summaryModelId
        self.translationModelId = translationModelId
        self.tagsModelId = tagsModelId
    }
}

struct AiSettings: Codable, Equatable, Sendable {
    var featureBindings: AiFeatureBindings
    var targetLanguage: String?
    var autoDraftNotesOnImport: Bool
    var enableTagSuggestions: Bool

    init(
        featureBindings: AiFeatureBindings = AiFeatureBindings(),
        targetLanguage: String? = nil,
        autoDraftNotesOnImport: Bool = false,
        enableTagSuggestions: Bool = false
    ) {
        self.featureBindings = featureBindings
        self.targetLanguage = targetLanguage
        self.autoDraftNotesOnImport = autoDraftNotesOnImport
        self.enableTagSuggestions = enableTagSuggestions
    }

    private enum CodingKeys: String, CodingKey {
        case featureBindings, targetLanguage, autoDraftNotesOnImport, enableTagSuggestions
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        featureBindings = try container.decodeIfPresent(AiFeatureBindings.self, forKey: .featureBindings) ?? AiFeatureBindings()
        targetLanguage = try container.decodeIfPresent(String.self, forKey: .targetLanguage)
        autoDraftNotesOnImport = try container.decodeIfPresent(Bool.self, forKey: .autoDraftNotesOnImport) ?? false
        enableTagSuggestions = try container.decodeIfPresent(Bool.self, forKey: .enableTagSuggestions) ?? false
    }
}

struct AiSnapshot: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let providers: [AiProviderView]
    let settings: AiSettings
    let presets: [AiProviderPreset]
    let hasWorkingProvider: Bool
    let updatedAt: String?

    static let empty = AiSnapshot(
        schemaVersion: 1,
        providers: [],
        settings: AiSettings(),
        presets: [],
        hasWorkingProvider: false,
        updatedAt: nil
    )

    var enabledModelOptions: [AiEnabledModelOption] {
        var options: [AiEnabledModelOption] = []
        for provider in providers where provider.enabled {
            for modelId in provider.catalog.enabledModels {
                options.append(
                    AiEnabledModelOption(
                        ref: "\(provider.id)::\(modelId)",
                        providerId: provider.id,
                        providerName: provider.name,
                        providerIcon: provider.icon,
                        presetId: provider.presetId,
                        modelId: modelId,
                        needsApiKey: provider.status == .needsConfig
                    )
                )
            }
        }
        return options
    }

    func preset(for presetId: String?) -> AiProviderPreset? {
        guard let presetId, !presetId.isEmpty else { return nil }
        return presets.first { $0.id == presetId }
    }
}

struct AiEnabledModelOption: Identifiable, Equatable, Hashable, Sendable {
    let ref: String
    let providerId: String
    let providerName: String
    let providerIcon: String?
    let presetId: String?
    let modelId: String
    let needsApiKey: Bool

    var id: String { ref }
    var displayLabel: String { "\(providerName) / \(modelId)" }
}

struct AiConnectionTestResult: Codable, Equatable, Sendable {
    let ok: Bool
    let latencyMs: Int
    let message: String
    let status: String
    let modelId: String?
}

struct AiDraftNoteResult: Codable, Equatable, Sendable {
    let status: String
    let key: String?
    let text: String?
    let source: String?
    let updatedAt: String?
    let revision: String?
    let providerId: String?
    let providerName: String?
    let modelId: String?
    let existingText: String?
    let existingSource: String?
    let existingUpdatedAt: String?

    var needsConfirmation: Bool {
        status == "needs-confirmation"
    }

    var isSaved: Bool {
        status == "saved"
    }
}

struct AiFillMissingNotesItem: Codable, Equatable, Sendable {
    let leafId: String?
    let title: String?
    let status: String
    let text: String?
    let error: String?
}

struct AiFillMissingNotesResult: Codable, Equatable, Sendable {
    let sourceId: String
    let groupNote: AiFillMissingNotesItem
    let skillNotes: [AiFillMissingNotesItem]
    let savedCount: Int
    let skippedCount: Int
    let failedCount: Int
}

struct AiDocumentTranslationResult: Codable, Equatable, Sendable {
    let translatedContent: String
    let targetLanguage: String
    let contentHash: String
    let providerId: String
    let providerName: String
    let modelId: String
    let translatedAt: String
    let fromCache: Bool
}

struct AiTagSuggestionItem: Codable, Identifiable, Equatable, Sendable {
    let title: String
    let isExisting: Bool
    let accentRawValue: String
    let tagId: String?

    var id: String {
        "\(tagId ?? "new"):\(title.lowercased())"
    }

    var accent: DesktopAccentColor {
        DesktopAccentColor(rawValue: accentRawValue) ?? .blue
    }
}

struct AiTagSuggestionsResult: Codable, Equatable, Sendable {
    let sourceId: String
    let suggestions: [AiTagSuggestionItem]
    let providerId: String
    let providerName: String
    let modelId: String
}

enum AiPayloadCodec {
    static func decode<T: Decodable>(_ type: T.Type, from response: BridgeResponse) throws -> T {
        guard response.ok else {
            let issue = response.errors.first
            let message = issue?.message ?? "AI request failed"
            throw BridgeClientError.commandFailed(message, response: response)
        }
        guard let rawValue = response.data?.value else {
            throw BridgeClientError.emptyResponse
        }
        let jsonData = try JSONSerialization.data(withJSONObject: rawValue)
        return try JSONDecoder().decode(T.self, from: jsonData)
    }

    static func decodeNested<T: Decodable>(_ type: T.Type, key: String, from response: BridgeResponse) throws -> T {
        guard response.ok else {
            let issue = response.errors.first
            let message = issue?.message ?? "AI request failed"
            throw BridgeClientError.commandFailed(message, response: response)
        }
        guard let dict = response.data?.value as? [String: Any],
              let nested = dict[key] else {
            throw BridgeClientError.emptyResponse
        }
        let jsonData = try JSONSerialization.data(withJSONObject: nested)
        return try JSONDecoder().decode(T.self, from: jsonData)
    }
}
