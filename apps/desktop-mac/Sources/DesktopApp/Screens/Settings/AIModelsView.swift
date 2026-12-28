import AppKit
import SwiftUI

struct AIModelsView: View {
    @Environment(\.locale) private var locale
    @Bindable var viewModel: AIModelsViewModel
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    var isEmbedded: Bool = false
    let onClose: () -> Void

    @State private var selectedProviderId: String?
    @State private var isAddProviderPresented = false
    @State private var searchQuery = ""
    @State private var bannerError: String?
    @State private var isModelSettingsExpanded = true
    @State private var isFeatureOverridesExpanded = false
    @State private var didAutoSyncOverridesExpansion = false

    private var colorScheme: ColorScheme {
        theme == .dark ? .dark : .light
    }

    private var selectedProvider: AiProviderView? {
        guard let selectedProviderId else { return nil }
        return viewModel.snapshot.providers.first(where: { $0.id == selectedProviderId })
    }

    private var filteredProviders: [AiProviderView] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return viewModel.snapshot.providers }
        return viewModel.snapshot.providers.filter { provider in
            if provider.name.lowercased().contains(query) { return true }
            if provider.endpoint.lowercased().contains(query) { return true }
            if let presetId = provider.presetId, presetId.lowercased().contains(query) { return true }
            return provider.allKnownModels.contains { $0.lowercased().contains(query) }
        }
    }

    private var activeFeatureOverrideCount: Int {
        let bindings = viewModel.snapshot.settings.featureBindings
        return [bindings.summaryModelId, bindings.translationModelId, bindings.tagsModelId]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .count
    }

    private var defaultModelSummaryLabel: String {
        let bindings = viewModel.snapshot.settings.featureBindings
        let trimmed = bindings.defaultModelId?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let trimmed, !trimmed.isEmpty else {
            return t("ai.models.none_selected")
        }
        if let option = viewModel.snapshot.enabledModelOptions.first(where: { $0.ref == trimmed }) {
            return option.displayLabel
        }
        return trimmed
    }

    var body: some View {
        Group {
            if isEmbedded {
                embeddedBody
            } else {
                standaloneBody
            }
        }
        .environment(\.colorScheme, colorScheme)
        .task {
            await viewModel.loadSnapshot()
            syncInitialFeatureOverridesExpansionIfNeeded()
        }
        .onChange(of: activeFeatureOverrideCount) { _, _ in
            syncInitialFeatureOverridesExpansionIfNeeded()
        }
    }

    private var standaloneBody: some View {
        Group {
            if let provider = selectedProvider {
                AIProviderDetailView(
                    viewModel: viewModel,
                    provider: provider,
                    preset: viewModel.snapshot.preset(for: provider.presetId),
                    theme: theme,
                    accent: accent,
                    isEmbedded: false,
                    onBack: { selectedProviderId = nil },
                    onDeleted: { selectedProviderId = nil }
                )
            } else {
                overviewContent
            }
        }
        .background(AppTheme.pageBackground(for: theme))
        .sheet(isPresented: $isAddProviderPresented) {
            AIAddProviderSheet(
                viewModel: viewModel,
                theme: theme,
                accent: accent,
                isEmbedded: false,
                onDismiss: { isAddProviderPresented = false },
                onSelectProvider: { providerId in
                    isAddProviderPresented = false
                    selectedProviderId = providerId
                }
            )
            .frame(minWidth: 640, minHeight: 520)
            .environment(\.locale, locale)
        }
    }

    private var embeddedBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let errorMessage = bannerError ?? viewModel.lastError {
                errorBanner(errorMessage)
            }

            if let provider = selectedProvider {
                AIProviderDetailView(
                    viewModel: viewModel,
                    provider: provider,
                    preset: viewModel.snapshot.preset(for: provider.presetId),
                    theme: theme,
                    accent: accent,
                    isEmbedded: true,
                    onBack: { selectedProviderId = nil },
                    onDeleted: { selectedProviderId = nil }
                )
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                }
            } else if isAddProviderPresented {
                AIAddProviderSheet(
                    viewModel: viewModel,
                    theme: theme,
                    accent: accent,
                    isEmbedded: true,
                    onDismiss: { isAddProviderPresented = false },
                    onSelectProvider: { providerId in
                        isAddProviderPresented = false
                        selectedProviderId = providerId
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                }
            } else {
                providersListCard
                featureModelsCard
            }
        }
    }

    private func syncInitialFeatureOverridesExpansionIfNeeded() {
        guard !didAutoSyncOverridesExpansion else { return }
        if activeFeatureOverrideCount > 0 {
            isFeatureOverridesExpanded = true
            didAutoSyncOverridesExpansion = true
        }
    }

    private var overviewContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            overviewHeader
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .background(AppTheme.detailHeaderBackground(for: theme))

            Divider()
                .overlay(AppTheme.cardStroke(for: theme))

            if let errorMessage = bannerError ?? viewModel.lastError {
                errorBanner(errorMessage)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
            }

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 14) {
                    providersListCard
                    featureModelsCard
                }
                .padding(20)
            }
        }
    }

    private var overviewHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(AppTheme.aiAccentBackground(for: accent, in: theme))
                Image(systemName: "sparkles")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppTheme.aiAccentForeground(for: accent, in: theme))
            }
            .frame(width: 28, height: 28)
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(AppTheme.aiAccentBorder(for: accent, in: theme), lineWidth: 0.75)
            }

            Text(t("ai.models.title"))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary(for: theme))

            Spacer(minLength: 12)

            if viewModel.isLoading {
                ProgressView()
                    .controlSize(.small)
            }

            Button(action: onClose) {
                Text(t("ai.models.done"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 14)
                    .frame(height: 28)
                    .background(AppTheme.brand(for: accent, in: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
        }
    }

    private var featureModelsCard: some View {
        let bindings = viewModel.snapshot.settings.featureBindings
        let options = viewModel.snapshot.enabledModelOptions
        let overrideCount = activeFeatureOverrideCount
        let cardFill = isEmbedded ? AppTheme.pageBackground(for: theme) : AppTheme.surface(for: theme)

        return VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    isModelSettingsExpanded.toggle()
                }
            } label: {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: isModelSettingsExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .frame(width: 12)

                    Text(t("ai.models.defaults.title"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))

                    Spacer(minLength: 8)

                    if !isModelSettingsExpanded {
                        Text(defaultModelSummaryLabel)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Text(t(isModelSettingsExpanded ? "ai.models.collapse" : "ai.models.expand"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isModelSettingsExpanded {
                Divider()
                    .overlay(AppTheme.cardStroke(for: theme))

                modelBindingRow(
                    title: t("ai.models.default_model"),
                    selectedRef: bindings.defaultModelId,
                    emptyLabel: t("ai.models.none_selected"),
                    allowClearToUseDefault: false,
                    options: options,
                    onSelect: { ref in
                        updateBinding {
                            try await viewModel.updateSettings(defaultModelId: .some(ref))
                        }
                    }
                )

                Divider()
                    .overlay(AppTheme.cardStroke(for: theme))

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        isFeatureOverridesExpanded.toggle()
                    }
                } label: {
                    HStack(alignment: .center, spacing: 8) {
                        Image(systemName: isFeatureOverridesExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                            .frame(width: 12)

                        Text(t("ai.models.feature_overrides.title"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(AppTheme.textPrimary(for: theme))

                        Spacer(minLength: 8)

                        Text(
                            overrideCount > 0
                                ? t("ai.models.feature_overrides.custom_count", overrideCount)
                                : t("ai.models.use_default")
                        )
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(
                            overrideCount > 0
                                ? AppTheme.brand(for: accent, in: theme)
                                : AppTheme.textMuted(for: theme)
                        )
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isFeatureOverridesExpanded {
                    VStack(alignment: .leading, spacing: 10) {
                        modelBindingRow(
                            title: t("ai.models.feature.summary"),
                            selectedRef: bindings.summaryModelId,
                            emptyLabel: t("ai.models.use_default"),
                            allowClearToUseDefault: true,
                            options: options,
                            onSelect: { ref in
                                updateBinding {
                                    try await viewModel.updateSettings(summaryModelId: .some(ref))
                                }
                            }
                        )

                        modelBindingRow(
                            title: t("ai.models.feature.translation"),
                            selectedRef: bindings.translationModelId,
                            emptyLabel: t("ai.models.use_default"),
                            allowClearToUseDefault: true,
                            options: options,
                            onSelect: { ref in
                                updateBinding {
                                    try await viewModel.updateSettings(translationModelId: .some(ref))
                                }
                            }
                        )

                        modelBindingRow(
                            title: t("ai.models.feature.tags"),
                            selectedRef: bindings.tagsModelId,
                            emptyLabel: t("ai.models.use_default"),
                            allowClearToUseDefault: true,
                            options: options,
                            onSelect: { ref in
                                updateBinding {
                                    try await viewModel.updateSettings(tagsModelId: .some(ref))
                                }
                            }
                        )
                    }
                    .padding(.leading, 18)
                    .padding(.top, 2)
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(cardFill)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
        }
    }

    private func modelBindingRow(
        title: String,
        selectedRef: String?,
        emptyLabel: String,
        allowClearToUseDefault: Bool,
        options: [AiEnabledModelOption],
        onSelect: @escaping (String?) -> Void
    ) -> some View {
        let trimmedSelected = selectedRef?.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeOption = trimmedSelected.flatMap { ref in
            options.first(where: { $0.ref == ref })
        }
        let displayTitle: String = {
            if let activeOption {
                return activeOption.displayLabel
            }
            if let trimmedSelected, !trimmedSelected.isEmpty {
                return trimmedSelected
            }
            return emptyLabel
        }()

        return HStack(alignment: .center, spacing: 12) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AppTheme.textPrimary(for: theme))

            Spacer(minLength: 12)

            Menu {
                if allowClearToUseDefault {
                    Button {
                        onSelect(nil)
                    } label: {
                        if trimmedSelected == nil || trimmedSelected?.isEmpty == true {
                            Label(emptyLabel, systemImage: "checkmark")
                        } else {
                            Text(emptyLabel)
                        }
                    }
                    if !options.isEmpty {
                        Divider()
                    }
                } else if options.isEmpty {
                    Text(t("ai.models.none_selected"))
                }

                ForEach(options) { option in
                    Button {
                        onSelect(option.ref)
                    } label: {
                        let labelText = option.needsApiKey
                            ? "\(option.displayLabel) · \(t("ai.models.status.needs_config"))"
                            : option.displayLabel
                        if option.ref == trimmedSelected {
                            Label(labelText, systemImage: "checkmark")
                        } else {
                            Text(labelText)
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    if let activeOption {
                        ProviderIconView(
                            iconKey: activeOption.providerIcon,
                            presetId: activeOption.presetId,
                            size: 14,
                            theme: theme
                        )
                    }

                    Text(displayTitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(
                            (trimmedSelected == nil || trimmedSelected?.isEmpty == true)
                                ? AppTheme.textMuted(for: theme)
                                : AppTheme.textPrimary(for: theme)
                        )
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if activeOption?.needsApiKey == true {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(AppTheme.statusWarning(for: theme))
                            .help(t("ai.models.status.needs_config"))
                    }

                    Spacer(minLength: 6)

                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                }
                .padding(.horizontal, 10)
                .frame(width: 280, height: 30, alignment: .leading)
                .background(isEmbedded ? AppTheme.surface(for: theme) : AppTheme.pageBackground(for: theme))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    private var providersListCard: some View {
        let cardFill = AppTheme.surface(for: theme)
        let fieldFill = AppTheme.pageBackground(for: theme)

        return Group {
            if isEmbedded && viewModel.snapshot.providers.isEmpty {
                // Single compact row when no providers are configured yet.
                HStack(alignment: .center, spacing: 12) {
                    Text(t("ai.models.providers.title"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))

                    Text(t("ai.models.empty.title"))
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .lineLimit(1)

                    if viewModel.isLoading {
                        ProgressView()
                            .controlSize(.mini)
                    }

                    Spacer(minLength: 8)

                    addProviderButton
                }
                .frame(minHeight: SettingsView.actionControlHeight)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 10) {
                        Text(t("ai.models.providers.title"))
                            .font(.system(size: isEmbedded ? 13 : 12, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary(for: theme))

                        if viewModel.isLoading {
                            ProgressView()
                                .controlSize(.mini)
                        }

                        Spacer(minLength: 8)

                        if !viewModel.snapshot.providers.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(AppTheme.textMuted(for: theme))

                                TextField(
                                    "",
                                    text: $searchQuery,
                                    prompt: Text(t("ai.models.search_placeholder"))
                                        .foregroundStyle(AppTheme.searchPlaceholder(for: theme))
                                )
                                .textFieldStyle(.plain)
                                .font(.system(size: 12))
                                .foregroundStyle(AppTheme.textPrimary(for: theme))

                                if !searchQuery.isEmpty {
                                    Button {
                                        searchQuery = ""
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 11))
                                            .foregroundStyle(AppTheme.textMuted(for: theme))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 9)
                            .frame(width: 200, height: 28)
                            .background(fieldFill)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                            .overlay {
                                RoundedRectangle(cornerRadius: 7)
                                    .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                            }
                        }

                        addProviderButton
                    }

                    if viewModel.snapshot.providers.isEmpty {
                        emptyProvidersState
                    } else if filteredProviders.isEmpty {
                        Text(t("ai.models.search_placeholder"))
                            .font(.system(size: 12))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 16)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(filteredProviders) { provider in
                                AIProviderRow(
                                    provider: provider,
                                    theme: theme,
                                    accent: accent,
                                    locale: locale,
                                    isEmbedded: isEmbedded,
                                    onOpen: { selectedProviderId = provider.id },
                                    onToggle: { enabled in
                                        updateBinding {
                                            try await viewModel.toggleProvider(providerId: provider.id, enabled: enabled)
                                        }
                                    }
                                )
                            }
                        }
                    }
                }
                .padding(isEmbedded ? 0 : 14)
                .background {
                    if !isEmbedded {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(cardFill)
                    }
                }
                .overlay {
                    if !isEmbedded {
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                    }
                }
            }
        }
    }

    private var addProviderButton: some View {
        Button {
            isAddProviderPresented = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .bold))
                Text(t("ai.models.add_provider"))
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(AppTheme.aiAccentForeground(for: accent, in: theme))
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(AppTheme.aiAccentBackground(for: accent, in: theme))
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .stroke(AppTheme.aiAccentBorder(for: accent, in: theme), lineWidth: 0.75)
            }
        }
        .buttonStyle(.plain)
    }

    private var emptyProvidersState: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(AppTheme.aiAccentBackground(for: accent, in: theme))
                    .frame(width: 44, height: 44)
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(AppTheme.aiAccentForeground(for: accent, in: theme))
            }

            Text(t("ai.models.empty.title"))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary(for: theme))

            Text(t("ai.models.empty.subtitle"))
                .font(.system(size: 12))
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            Button {
                isAddProviderPresented = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                    Text(t("ai.models.add_provider"))
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(AppTheme.brand(for: accent, in: theme))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.statusError(for: theme))

            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
                .lineLimit(2)

            Spacer(minLength: 8)

            Button {
                bannerError = nil
                viewModel.lastError = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(AppTheme.statusError(for: theme).opacity(theme == .dark ? 0.18 : 0.11))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(AppTheme.statusError(for: theme).opacity(0.35), lineWidth: 0.75)
        }
    }

    private func updateBinding(_ operation: @escaping @MainActor () async throws -> Void) {
        Task {
            do {
                try await operation()
                bannerError = nil
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    private func t(_ key: String, _ arguments: CVarArg...) -> String {
        L10n.string(key, locale: locale, arguments: arguments)
    }
}

// MARK: - Provider Row

struct AIProviderRow: View {
    let provider: AiProviderView
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let locale: Locale
    var isEmbedded: Bool = false
    let onOpen: () -> Void
    let onToggle: (Bool) -> Void

    @State private var isHovered = false

    private var endpointHost: String {
        if let url = URL(string: provider.endpoint), let host = url.host, !host.isEmpty {
            if let port = url.port {
                return "\(host):\(port)"
            }
            return host
        }
        return provider.endpoint
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: onOpen) {
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(AppTheme.surface(for: theme))
                        ProviderIconView(
                            iconKey: provider.icon,
                            presetId: provider.presetId,
                            size: 22,
                            theme: theme
                        )
                    }
                    .frame(width: 36, height: 36)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .center, spacing: 7) {
                            Text(provider.name)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary(for: theme))
                                .lineLimit(1)

                            AIProviderStatusBadge(status: provider.status, theme: theme, locale: locale)
                        }

                        Text("\(endpointHost) · \(L10n.string("ai.models.provider.models_count", locale: locale, arguments: [provider.catalog.enabledModels.count]))")
                            .font(.system(size: 11))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: 8)

                    credentialBadge
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Toggle(provider.name, isOn: Binding(
                get: { provider.enabled },
                set: { onToggle($0) }
            ))
            .toggleStyle(SkillFlowSwitchToggleStyle(theme: theme, accent: accent))

            Button(action: onOpen) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .frame(width: 18, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(AppTheme.pageBackground(for: theme))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(
                    isHovered
                        ? AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.42 : 0.30)
                        : AppTheme.cardStroke(for: theme),
                    lineWidth: isHovered ? 1 : 0.75
                )
        }
        .opacity(provider.enabled ? 1.0 : 0.72)
        .onHover { isHovered = $0 }
    }

    @ViewBuilder
    private var credentialBadge: some View {
        if provider.isLocalService {
            Text(L10n.string("ai.models.provider.no_key", locale: locale))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(AppTheme.surface(for: theme))
                .clipShape(Capsule())
                .overlay {
                    Capsule()
                        .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.5)
                }
        } else if provider.apiKeyConfigured, let hint = provider.apiKeyHint, !hint.isEmpty {
            Text(hint)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(AppTheme.surface(for: theme))
                .clipShape(Capsule())
                .overlay {
                    Capsule()
                        .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.5)
                }
        }
    }
}

// MARK: - Provider Status Badge

private struct AIProviderStatusBadge: View {
    let status: AiProviderStatus
    let theme: DesktopThemeMode
    let locale: Locale

    private var label: String {
        switch status {
        case .connected:
            return L10n.string("ai.models.status.connected", locale: locale)
        case .available:
            return L10n.string("ai.models.status.available", locale: locale)
        case .needsConfig:
            return L10n.string("ai.models.status.needs_config", locale: locale)
        case .error:
            return L10n.string("ai.models.status.error", locale: locale)
        case .unavailable:
            return L10n.string("ai.models.status.unavailable", locale: locale)
        }
    }

    private var tint: Color {
        switch status {
        case .connected:
            return AppTheme.statusSuccess(for: theme)
        case .available:
            return AppTheme.brand(for: .blue, in: theme)
        case .needsConfig:
            return AppTheme.statusWarning(for: theme)
        case .error:
            return AppTheme.statusError(for: theme)
        case .unavailable:
            return AppTheme.textMuted(for: theme)
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            if status == .needsConfig {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9, weight: .semibold))
            } else {
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
            }
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(tint.opacity(theme == .dark ? 0.18 : 0.12))
        .clipShape(Capsule())
        .overlay {
            Capsule()
                .stroke(tint.opacity(status == .needsConfig ? 0.45 : 0.25), lineWidth: 0.5)
        }
    }
}

// MARK: - Add Provider Sheet

struct AIAddProviderSheet: View {
    private enum Mode: Equatable {
        case browse
        case configurePreset(AiProviderPreset)
        case custom
    }

    @Environment(\.locale) private var locale
    @Bindable var viewModel: AIModelsViewModel
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    var isEmbedded: Bool = false
    let onDismiss: () -> Void
    let onSelectProvider: (String) -> Void

    @State private var mode: Mode = .browse
    @State private var searchQuery = ""
    @State private var selectedRegionId: String?
    @State private var presetApiKey = ""
    @State private var customName = ""
    @State private var customKind: AiProviderKind = .remoteApi
    @State private var customEndpoint = ""
    @State private var customApiKey = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    private var colorScheme: ColorScheme {
        theme == .dark ? .dark : .light
    }

    private var configuredProviderByPresetId: [String: AiProviderView] {
        var result: [String: AiProviderView] = [:]
        for provider in viewModel.snapshot.providers {
            if let presetId = provider.presetId, result[presetId] == nil {
                result[presetId] = provider
            }
        }
        return result
    }

    private var filteredPresets: [AiProviderPreset] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return viewModel.snapshot.presets }
        return viewModel.snapshot.presets.filter { preset in
            if preset.name.lowercased().contains(query) { return true }
            if preset.id.lowercased().contains(query) { return true }
            if preset.endpoint.lowercased().contains(query) { return true }
            if let note = preset.note, note.lowercased().contains(query) { return true }
            return false
        }
    }

    private func presets(for kind: AiProviderPresetKind) -> [AiProviderPreset] {
        filteredPresets.filter { $0.kind == kind }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            sheetHeader
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .background(AppTheme.detailHeaderBackground(for: theme))

            Divider()
                .overlay(AppTheme.cardStroke(for: theme))

            switch mode {
            case .browse:
                browseContent
            case let .configurePreset(preset):
                configurePresetContent(preset)
            case .custom:
                customProviderContent
            }
        }
        .background(AppTheme.pageBackground(for: theme))
        .environment(\.colorScheme, colorScheme)
    }

    private var sheetHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            if mode != .browse || isEmbedded {
                Button {
                    errorMessage = nil
                    if mode != .browse {
                        mode = .browse
                    } else {
                        onDismiss()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                        if isEmbedded && mode == .browse {
                            Text(t("ai.models.providers.title"))
                                .font(.system(size: 12, weight: .medium))
                        }
                    }
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .padding(.horizontal, isEmbedded && mode == .browse ? 8 : 0)
                    .frame(minWidth: 26, minHeight: 26)
                    .background(AppTheme.pageBackground(for: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                    }
                }
                .buttonStyle(.plain)
            }

            Text(headerTitle)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary(for: theme))

            Spacer(minLength: 12)

            if !isEmbedded {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .frame(width: 26, height: 26)
                        .background(AppTheme.pageBackground(for: theme))
                        .clipShape(Circle())
                        .overlay {
                            Circle()
                                .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                        }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var headerTitle: String {
        switch mode {
        case .browse:
            return t("ai.models.add_provider")
        case let .configurePreset(preset):
            return preset.name
        case .custom:
            return t("ai.models.add_custom")
        }
    }

    private var browseContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                    TextField(
                        "",
                        text: $searchQuery,
                        prompt: Text(t("ai.models.search_placeholder"))
                            .foregroundStyle(AppTheme.searchPlaceholder(for: theme))
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))

                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(AppTheme.textMuted(for: theme))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(AppTheme.surface(for: theme))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                }

                Button {
                    errorMessage = nil
                    customName = ""
                    customKind = .remoteApi
                    customEndpoint = ""
                    customApiKey = ""
                    mode = .custom
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                        Text(t("ai.models.add_custom"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(AppTheme.surface(for: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)

            if isEmbedded {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 18) {
                        presetGroupSection(title: t("ai.models.group.local"), presets: presets(for: .local))
                        presetGroupSection(title: t("ai.models.group.vendor"), presets: presets(for: .vendor))
                        presetGroupSection(title: t("ai.models.group.relay"), presets: presets(for: .relay))
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }
                .frame(height: 360)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 18) {
                        presetGroupSection(title: t("ai.models.group.local"), presets: presets(for: .local))
                        presetGroupSection(title: t("ai.models.group.vendor"), presets: presets(for: .vendor))
                        presetGroupSection(title: t("ai.models.group.relay"), presets: presets(for: .relay))
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 20)
                }
            }
        }
    }

    @ViewBuilder
    private func presetGroupSection(title: String, presets: [AiProviderPreset]) -> some View {
        if !presets.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.system(size: 11, weight: .bold))
                    .textCase(.uppercase)
                    .foregroundStyle(AppTheme.textMuted(for: theme))

                LazyVGrid(
                    columns: [
                        GridItem(.flexible(minimum: 170), spacing: 10),
                        GridItem(.flexible(minimum: 170), spacing: 10),
                        GridItem(.flexible(minimum: 170), spacing: 10),
                    ],
                    spacing: 10
                ) {
                    ForEach(presets) { preset in
                        let existing = configuredProviderByPresetId[preset.id]
                        PresetCardButton(
                            preset: preset,
                            isConfigured: existing != nil,
                            theme: theme,
                            accent: accent
                        ) {
                            if let existing {
                                onSelectProvider(existing.id)
                            } else {
                                errorMessage = nil
                                selectedRegionId = preset.regions?.first?.id
                                presetApiKey = ""
                                mode = .configurePreset(preset)
                            }
                        }
                    }
                }
            }
        }
    }

    private func configurePresetContent(_ preset: AiProviderPreset) -> some View {
        let activeRegion = preset.regions?.first(where: { $0.id == selectedRegionId }) ?? preset.regions?.first
        let resolvedEndpoint = activeRegion?.endpoint ?? preset.endpoint
        let resolvedKeysUrl = activeRegion?.keysUrl ?? preset.keysUrl
        let requiresKey = preset.noKey != true && preset.sourceKind != .localService

        return VStack(alignment: .leading, spacing: 0) {
            sheetScrollContainer {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10)
                                .fill(AppTheme.surface(for: theme))
                            ProviderIconView(iconKey: preset.icon, presetId: preset.id, size: 24, theme: theme)
                        }
                        .frame(width: 42, height: 42)
                        .overlay {
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text(preset.name)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary(for: theme))
                            if let note = preset.note, !note.isEmpty {
                                Text(note)
                                    .font(.system(size: 12))
                                    .foregroundStyle(AppTheme.textMuted(for: theme))
                            }
                        }
                    }

                    if let regions = preset.regions, !regions.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(preset.regionLabel ?? t("ai.models.provider.region"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary(for: theme))

                            WrappingHStack(horizontalSpacing: 8, verticalSpacing: 8) {
                                ForEach(regions) { region in
                                    let isSelected = (selectedRegionId ?? regions.first?.id) == region.id
                                    Button {
                                        selectedRegionId = region.id
                                    } label: {
                                        Text(region.name)
                                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                            .foregroundStyle(
                                                isSelected
                                                    ? AppTheme.brand(for: accent, in: theme)
                                                    : AppTheme.textPrimary(for: theme)
                                            )
                                            .padding(.horizontal, 11)
                                            .frame(height: 28)
                                            .background(
                                                isSelected
                                                    ? AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.22 : 0.12)
                                                    : AppTheme.surface(for: theme)
                                            )
                                            .clipShape(RoundedRectangle(cornerRadius: 7))
                                            .overlay {
                                                RoundedRectangle(cornerRadius: 7)
                                                    .stroke(
                                                        isSelected
                                                            ? AppTheme.brand(for: accent, in: theme).opacity(0.45)
                                                            : AppTheme.cardStroke(for: theme),
                                                        lineWidth: 0.75
                                                    )
                                            }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text(t("ai.models.provider.endpoint"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary(for: theme))

                        Text(resolvedEndpoint)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(AppTheme.surface(for: theme))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                            }
                    }

                    if requiresKey {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(t("ai.models.provider.api_key"))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                                Spacer()
                                if let resolvedKeysUrl, let url = URL(string: resolvedKeysUrl) {
                                    Button {
                                        NSWorkspace.shared.open(url)
                                    } label: {
                                        HStack(spacing: 3) {
                                            Text(url.host ?? "API Keys")
                                                .font(.system(size: 11, weight: .medium))
                                            Image(systemName: "arrow.up.forward.square")
                                                .font(.system(size: 10))
                                        }
                                        .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            SecureField(
                                "",
                                text: $presetApiKey,
                                prompt: Text(t("ai.models.provider.api_key_placeholder"))
                                    .foregroundStyle(AppTheme.searchPlaceholder(for: theme))
                            )
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(AppTheme.textPrimary(for: theme))
                            .padding(.horizontal, 10)
                            .frame(height: 34)
                            .background(AppTheme.surface(for: theme))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                            }
                            .onSubmit {
                                submitPreset(preset)
                            }
                        }
                    } else {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.shield")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(AppTheme.statusSuccess(for: theme))
                            Text(t("ai.models.provider.no_key"))
                                .font(.system(size: 12))
                                .foregroundStyle(AppTheme.textMuted(for: theme))
                        }
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(AppTheme.statusError(for: theme))
                    }
                }
                .padding(20)
            }

            Divider()
                .overlay(AppTheme.cardStroke(for: theme))

            HStack {
                Spacer()
                Button(t("ai.models.add_dialog.cancel")) {
                    mode = .browse
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .padding(.horizontal, 12)
                .frame(height: 30)

                Button {
                    submitPreset(preset)
                } label: {
                    HStack(spacing: 6) {
                        if isSubmitting {
                            ProgressView().controlSize(.mini)
                        }
                        Text(t("ai.models.add_dialog.confirm"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .background(AppTheme.brand(for: accent, in: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(isSubmitting)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    private var customProviderContent: some View {
        let canSubmit = !customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !customEndpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isSubmitting

        return VStack(alignment: .leading, spacing: 0) {
            sheetScrollContainer {
                VStack(alignment: .leading, spacing: 14) {
                    formField(label: t("ai.models.provider.name")) {
                        TextField(
                            "",
                            text: $customName,
                            prompt: Text("My OpenAI Gateway")
                                .foregroundStyle(AppTheme.searchPlaceholder(for: theme))
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(AppTheme.surface(for: theme))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                        }
                    }

                    formField(label: t("ai.models.custom.kind")) {
                        SkillFlowSegmentedControl(
                            selection: $customKind,
                            options: [
                                .init(value: .remoteApi, title: t("ai.models.custom.kind.remote")),
                                .init(value: .localService, title: t("ai.models.custom.kind.local")),
                            ],
                            theme: theme,
                            accent: accent,
                            size: .regular
                        )
                        .frame(width: 260)
                    }

                    formField(label: t("ai.models.provider.endpoint")) {
                        TextField(
                            "",
                            text: $customEndpoint,
                            prompt: Text(
                                customKind == .localService
                                    ? "http://127.0.0.1:11434/v1"
                                    : "https://api.example.com/v1"
                            )
                            .foregroundStyle(AppTheme.searchPlaceholder(for: theme))
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(AppTheme.surface(for: theme))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                        }
                    }

                    if customKind == .remoteApi {
                        formField(label: t("ai.models.provider.api_key")) {
                            SecureField(
                                "",
                                text: $customApiKey,
                                prompt: Text(t("ai.models.provider.api_key_placeholder"))
                                    .foregroundStyle(AppTheme.searchPlaceholder(for: theme))
                            )
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(AppTheme.textPrimary(for: theme))
                            .padding(.horizontal, 10)
                            .frame(height: 34)
                            .background(AppTheme.surface(for: theme))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                            }
                        }
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(AppTheme.statusError(for: theme))
                    }
                }
                .padding(20)
            }

            Divider()
                .overlay(AppTheme.cardStroke(for: theme))

            HStack {
                Spacer()
                Button(t("ai.models.add_dialog.cancel")) {
                    mode = .browse
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .padding(.horizontal, 12)
                .frame(height: 30)

                Button {
                    submitCustom()
                } label: {
                    HStack(spacing: 6) {
                        if isSubmitting {
                            ProgressView().controlSize(.mini)
                        }
                        Text(t("ai.models.add_dialog.confirm"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .background(AppTheme.brand(for: accent, in: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .opacity(canSubmit ? 1 : 0.45)
                }
                .buttonStyle(.plain)
                .disabled(!canSubmit)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private func sheetScrollContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if isEmbedded {
            content()
        } else {
            ScrollView(.vertical, showsIndicators: true) {
                content()
            }
        }
    }

    private func formField<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
            content()
        }
    }

    private func submitPreset(_ preset: AiProviderPreset) {
        guard !isSubmitting else { return }
        isSubmitting = true
        errorMessage = nil
        let trimmedKey = presetApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let regionId = selectedRegionId ?? preset.regions?.first?.id
        Task {
            defer { isSubmitting = false }
            do {
                let provider = try await viewModel.upsertProvider(
                    presetId: preset.id,
                    regionId: regionId,
                    apiKey: trimmedKey.isEmpty ? nil : trimmedKey
                )
                onSelectProvider(provider.id)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func submitCustom() {
        let name = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpoint = customEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !endpoint.isEmpty, !isSubmitting else { return }
        isSubmitting = true
        errorMessage = nil
        let trimmedKey = customApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            defer { isSubmitting = false }
            do {
                let provider = try await viewModel.upsertProvider(
                    name: name,
                    kind: customKind,
                    endpoint: endpoint,
                    noKey: customKind == .localService,
                    apiKey: (customKind == .remoteApi && !trimmedKey.isEmpty) ? trimmedKey : nil
                )
                onSelectProvider(provider.id)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func t(_ key: String, _ arguments: CVarArg...) -> String {
        L10n.string(key, locale: locale, arguments: arguments)
    }
}

private struct PresetCardButton: View {
    let preset: AiProviderPreset
    let isConfigured: Bool
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 8) {
                    ProviderIconView(iconKey: preset.icon, presetId: preset.id, size: 18, theme: theme)

                    Text(preset.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if isConfigured {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(AppTheme.statusSuccess(for: theme))
                    }
                }

                if let note = preset.note, !note.isEmpty {
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
            .background(AppTheme.surface(for: theme))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(
                        isHovered
                            ? AppTheme.brand(for: accent, in: theme).opacity(0.45)
                            : AppTheme.cardStroke(for: theme),
                        lineWidth: isHovered ? 1 : 0.75
                    )
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Provider Detail View (Instant-Save)

struct AIProviderDetailView: View {
    private enum FocusedField: Hashable {
        case name
        case endpoint
        case apiKey
        case customModels
    }

    enum PresentationStyle: Equatable {
        case pushed
        case modalSheet
    }

    @Environment(\.locale) private var locale
    @Bindable var viewModel: AIModelsViewModel
    let provider: AiProviderView
    let preset: AiProviderPreset?
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let isEmbedded: Bool
    let presentationStyle: PresentationStyle
    let onBack: () -> Void
    let onDeleted: () -> Void

    @State private var nameDraft: String
    @State private var endpointDraft: String
    @State private var apiKeyDraft = ""
    @State private var revealedApiKey: String?
    @State private var isShowingApiKey = false
    @State private var didCopyApiKey = false
    @State private var customModelsDraft = ""
    @State private var lastProbedModelId: String?
    @State private var isDeleteAlertPresented = false
    @State private var didDelete = false
    @State private var didCommitForDismiss = false
    @State private var actionError: String?
    @FocusState private var focusedField: FocusedField?

    init(
        viewModel: AIModelsViewModel,
        provider: AiProviderView,
        preset: AiProviderPreset?,
        theme: DesktopThemeMode,
        accent: DesktopAccentColor,
        isEmbedded: Bool = false,
        presentationStyle: PresentationStyle = .pushed,
        onBack: @escaping () -> Void,
        onDeleted: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.provider = provider
        self.preset = preset
        self.theme = theme
        self.accent = accent
        self.isEmbedded = isEmbedded
        self.presentationStyle = presentationStyle
        self.onBack = onBack
        self.onDeleted = onDeleted
        _nameDraft = State(initialValue: provider.name)
        _endpointDraft = State(initialValue: provider.endpoint)
    }

    private var activeRegion: AiProviderRegion? {
        guard let regions = preset?.regions, !regions.isEmpty else { return nil }
        if let regionId = provider.regionId,
           let matched = regions.first(where: { $0.id == regionId }) {
            return matched
        }
        return regions.first
    }

    private var websiteURL: URL? {
        let raw = activeRegion?.website ?? preset?.website
        guard let raw, !raw.isEmpty else { return nil }
        return URL(string: raw)
    }

    private var keysURL: URL? {
        let raw = activeRegion?.keysUrl ?? preset?.keysUrl
        guard let raw, !raw.isEmpty else { return nil }
        return URL(string: raw)
    }

    private var isTestingConnection: Bool {
        viewModel.testingConnectionProviderIds.contains(provider.id)
    }

    private var isFetchingModels: Bool {
        viewModel.fetchingModelsProviderIds.contains(provider.id)
    }

    private var firstEnabledModelId: String? {
        provider.catalog.enabledModels.first
    }

    private var isTestingAnyEnabledModel: Bool {
        provider.catalog.enabledModels.contains {
            viewModel.testingModelKeys.contains("\(provider.id)::\($0)")
        }
    }

    private var latestProbedModelResult: AiConnectionTestResult? {
        if let lastProbedModelId,
           let result = viewModel.modelTestByKey["\(provider.id)::\(lastProbedModelId)"] {
            return result
        }
        if let modelId = firstEnabledModelId,
           let result = viewModel.modelTestByKey["\(provider.id)::\(modelId)"] {
            return result
        }
        for modelId in provider.allKnownModels {
            if let result = viewModel.modelTestByKey["\(provider.id)::\(modelId)"] {
                return result
            }
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            detailHeader
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(AppTheme.detailHeaderBackground(for: theme))

            Divider()
                .overlay(AppTheme.cardStroke(for: theme))

            if let actionError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.statusError(for: theme))
                    Text(actionError)
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                        .lineLimit(2)
                    Spacer()
                    Button {
                        self.actionError = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(AppTheme.statusError(for: theme).opacity(theme == .dark ? 0.18 : 0.11))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 20)
                .padding(.top, 12)
            }

            if isEmbedded {
                VStack(alignment: .leading, spacing: 14) {
                    configurationCard
                    modelsCard
                }
                .padding(16)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 14) {
                        configurationCard
                        modelsCard
                    }
                    .padding(20)
                }
            }
        }
        .onChange(of: provider.id) { _, _ in
            nameDraft = provider.name
            endpointDraft = provider.endpoint
            apiKeyDraft = ""
            revealedApiKey = nil
            isShowingApiKey = false
            lastProbedModelId = nil
            actionError = nil
        }
        .onChange(of: provider.name) { _, newValue in
            if focusedField != .name {
                nameDraft = newValue
            }
        }
        .onChange(of: provider.endpoint) { _, newValue in
            if focusedField != .endpoint {
                endpointDraft = newValue
            }
        }
        .onChange(of: focusedField) { oldField, newField in
            if oldField == .name && newField != .name {
                commitNameIfChanged()
            }
            if oldField == .endpoint && newField != .endpoint {
                commitEndpointIfChanged()
            }
            if oldField == .apiKey && newField != .apiKey {
                saveApiKeyIfPresent()
            }
        }
        .onExitCommand {
            guard presentationStyle == .modalSheet else { return }
            commitAndDismiss()
        }
        .onDisappear {
            if !didDelete && !didCommitForDismiss {
                commitNameIfChanged()
                commitEndpointIfChanged()
                saveApiKeyIfPresent()
            }
            revealedApiKey = nil
            isShowingApiKey = false
        }
        .alert(
            t("ai.models.provider.delete_confirm.title", provider.name),
            isPresented: $isDeleteAlertPresented
        ) {
            Button(t("ai.models.add_dialog.cancel"), role: .cancel) {}
            Button(t("ai.models.provider.delete"), role: .destructive) {
                Task {
                    do {
                        try await viewModel.deleteProvider(providerId: provider.id)
                        didDelete = true
                        onDeleted()
                    } catch {
                        actionError = error.localizedDescription
                    }
                }
            }
        } message: {
            Text(t("ai.models.provider.delete_confirm.message"))
        }
    }

    private func commitAndDismiss() {
        guard !didDelete else {
            onBack()
            return
        }
        didCommitForDismiss = true
        commitNameIfChanged()
        commitEndpointIfChanged()
        saveApiKeyIfPresent()
        onBack()
    }

    private var detailHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            if presentationStyle == .pushed {
                Button {
                    commitAndDismiss()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text(t("ai.models.back"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .background(AppTheme.pageBackground(for: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                    }
                }
                .buttonStyle(.plain)

                Text("/")
                    .font(.system(size: 12))
                    .foregroundStyle(AppTheme.textMuted(for: theme).opacity(0.6))
            }

            ProviderIconView(iconKey: provider.icon, presetId: provider.presetId, size: 20, theme: theme)

            Text(provider.name)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
                .lineLimit(1)

            AIProviderStatusBadge(status: provider.status, theme: theme, locale: locale)

            Spacer(minLength: 8)

            if let websiteURL {
                Button {
                    NSWorkspace.shared.open(websiteURL)
                } label: {
                    HStack(spacing: 4) {
                        Text(websiteURL.host ?? websiteURL.absoluteString)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                        Image(systemName: "arrow.up.forward.square")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                }
                .buttonStyle(.plain)
            }

            Toggle(provider.name, isOn: Binding(
                get: { provider.enabled },
                set: { enabled in
                    runMutation {
                        try await viewModel.toggleProvider(providerId: provider.id, enabled: enabled)
                    }
                }
            ))
            .toggleStyle(SkillFlowSwitchToggleStyle(theme: theme, accent: accent))

            Rectangle()
                .fill(AppTheme.cardStroke(for: theme))
                .frame(width: 0.75, height: 18)

            Button {
                isDeleteAlertPresented = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .medium))
                    Text(t("ai.models.provider.delete"))
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(AppTheme.statusError(for: theme))
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(AppTheme.statusError(for: theme).opacity(theme == .dark ? 0.14 : 0.08))
                .clipShape(RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)

            if presentationStyle == .modalSheet {
                Button {
                    commitAndDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .frame(width: 26, height: 26)
                        .background(AppTheme.pageBackground(for: theme))
                        .clipShape(Circle())
                        .overlay {
                            Circle()
                                .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t("ai.models.done"))
            }
        }
    }

    private var configurationCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            configRow(label: t("ai.models.provider.name")) {
                TextField("", text: $nameDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .focused($focusedField, equals: .name)
                    .onSubmit { commitNameIfChanged() }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(AppTheme.pageBackground(for: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                    }
            }

            if let regions = preset?.regions, !regions.isEmpty {
                configRow(label: preset?.regionLabel ?? t("ai.models.provider.region")) {
                    WrappingHStack(horizontalSpacing: 8, verticalSpacing: 6) {
                        ForEach(regions) { region in
                            let isSelected = (provider.regionId ?? regions.first?.id) == region.id
                            Button {
                                guard !isSelected else { return }
                                runMutation {
                                    try await viewModel.setProviderRegion(providerId: provider.id, regionId: region.id)
                                }
                            } label: {
                                Text(region.name)
                                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(
                                        isSelected
                                            ? AppTheme.brand(for: accent, in: theme)
                                            : AppTheme.textPrimary(for: theme)
                                    )
                                    .padding(.horizontal, 10)
                                    .frame(height: 28)
                                    .background(
                                        isSelected
                                            ? AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.22 : 0.12)
                                            : AppTheme.pageBackground(for: theme)
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 7))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 7)
                                            .stroke(
                                                isSelected
                                                    ? AppTheme.brand(for: accent, in: theme).opacity(0.45)
                                                    : AppTheme.cardStroke(for: theme),
                                                lineWidth: 0.75
                                            )
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            configRow(label: t("ai.models.provider.endpoint")) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        TextField("", text: $endpointDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(AppTheme.textPrimary(for: theme))
                            .focused($focusedField, equals: .endpoint)
                            .onSubmit { commitEndpointIfChanged() }

                        if let connResult = viewModel.connectionTestByProviderId[provider.id] {
                            connectionResultPill(connResult)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(AppTheme.pageBackground(for: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                    }

                    Button {
                        runConnectionTest()
                    } label: {
                        HStack(spacing: 5) {
                            if isTestingConnection {
                                ProgressView().controlSize(.mini)
                            }
                            Text(
                                isTestingConnection
                                    ? t("ai.models.provider.testing")
                                    : t("ai.models.provider.test_connection")
                            )
                            .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                        .padding(.horizontal, 11)
                        .frame(height: 32)
                        .background(AppTheme.pageBackground(for: theme))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(isTestingConnection)
                }
            }

            if !provider.isLocalService {
                configRow(label: t("ai.models.provider.api_key")) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Group {
                                if isShowingApiKey, let revealedApiKey {
                                    TextField("", text: .constant(revealedApiKey))
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                                        .textSelection(.enabled)
                                } else {
                                    let placeholder = provider.apiKeyConfigured
                                        ? t("ai.models.provider.api_key_saved_placeholder", provider.apiKeyHint ?? "••••")
                                        : t("ai.models.provider.api_key_placeholder")
                                    SecureField(
                                        "",
                                        text: $apiKeyDraft,
                                        prompt: Text(placeholder)
                                            .foregroundStyle(AppTheme.searchPlaceholder(for: theme))
                                    )
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                                    .focused($focusedField, equals: .apiKey)
                                    .onSubmit { saveApiKeyIfPresent() }
                                }
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(AppTheme.pageBackground(for: theme))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                            }

                            if !apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                compactActionButton(
                                    t("ai.models.provider.save_key"),
                                    emphasized: true
                                ) {
                                    saveApiKeyIfPresent()
                                }
                            }

                            if provider.apiKeyConfigured {
                                compactActionButton(
                                    didCopyApiKey ? "✓" : t("ai.models.provider.copy_key")
                                ) {
                                    copyApiKey()
                                }

                                compactActionButton(
                                    isShowingApiKey
                                        ? t("ai.models.provider.hide_key")
                                        : t("ai.models.provider.show_key")
                                ) {
                                    toggleRevealApiKey()
                                }

                                compactActionButton(
                                    t("ai.models.provider.clear_key"),
                                    destructive: true
                                ) {
                                    clearApiKey()
                                }
                            }
                        }

                        if let keysURL {
                            Button {
                                NSWorkspace.shared.open(keysURL)
                            } label: {
                                HStack(spacing: 4) {
                                    Text(keysURL.host ?? keysURL.absoluteString)
                                        .font(.system(size: 11, weight: .medium))
                                    Image(systemName: "arrow.up.forward.square")
                                        .font(.system(size: 10))
                                }
                                .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(AppTheme.surface(for: theme))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
        }
    }

    private func connectionResultPill(_ result: AiConnectionTestResult) -> some View {
        let tint = result.ok ? AppTheme.statusSuccess(for: theme) : AppTheme.statusError(for: theme)
        let summaryText = result.ok
            ? (result.latencyMs > 0 ? "\(result.latencyMs)ms" : t("ai.models.status.connected"))
            : result.message
        return HStack(spacing: 4) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text(summaryText)
                .font(.system(size: 10.5, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 160, alignment: .trailing)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(tint.opacity(theme == .dark ? 0.16 : 0.10))
        .clipShape(Capsule())
        .help(result.message)
    }

    private var modelsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Text(t("ai.models.provider.models_section", provider.catalog.enabledModels.count))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))

                Spacer(minLength: 8)

                compactActionButton(t("ai.models.provider.select_all")) {
                    runMutation {
                        try await viewModel.selectAllModels(providerId: provider.id)
                    }
                }
                .disabled(provider.allKnownModels.isEmpty)
                .opacity(provider.allKnownModels.isEmpty ? 0.5 : 1)

                compactActionButton(t("ai.models.provider.clear_all")) {
                    runMutation {
                        try await viewModel.clearAllModels(providerId: provider.id)
                    }
                }
                .disabled(provider.catalog.enabledModels.isEmpty)
                .opacity(provider.catalog.enabledModels.isEmpty ? 0.5 : 1)

                Rectangle()
                    .fill(AppTheme.cardStroke(for: theme))
                    .frame(width: 0.75, height: 16)

                Button {
                    runMutation {
                        _ = try await viewModel.fetchProviderModels(providerId: provider.id)
                    }
                } label: {
                    HStack(spacing: 5) {
                        if isFetchingModels {
                            ProgressView().controlSize(.mini)
                        }
                        Text(
                            isFetchingModels
                                ? t("ai.models.provider.fetching")
                                : t("ai.models.provider.fetch_models")
                        )
                        .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(AppTheme.pageBackground(for: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isFetchingModels)

                Button {
                    let modelsToTest = provider.catalog.enabledModels
                    guard !modelsToTest.isEmpty else { return }
                    let providerId = provider.id
                    Task {
                        for modelId in modelsToTest {
                            guard !Task.isCancelled else { break }
                            lastProbedModelId = modelId
                            _ = await viewModel.testProviderModel(providerId: providerId, modelId: modelId)
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        if isTestingAnyEnabledModel {
                            ProgressView().controlSize(.mini)
                        }
                        Text(t("ai.models.provider.test_model"))
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(AppTheme.aiAccentForeground(for: accent, in: theme))
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(AppTheme.aiAccentBackground(for: accent, in: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(AppTheme.aiAccentBorder(for: accent, in: theme), lineWidth: 0.75)
                    }
                }
                .buttonStyle(.plain)
                .disabled(firstEnabledModelId == nil || isTestingAnyEnabledModel)
                .opacity((firstEnabledModelId == nil || isTestingAnyEnabledModel) ? 0.5 : 1)
            }

            if !provider.allKnownModels.isEmpty {
                WrappingHStack(horizontalSpacing: 7, verticalSpacing: 7) {
                    ForEach(provider.allKnownModels, id: \.self) { modelId in
                        modelCapsule(modelId)
                    }
                }
            }

            if let probeResult = latestProbedModelResult {
                let tint = probeResult.ok ? AppTheme.statusSuccess(for: theme) : AppTheme.statusError(for: theme)
                HStack(spacing: 6) {
                    Circle()
                        .fill(tint)
                        .frame(width: 6, height: 6)
                    if let modelId = probeResult.modelId {
                        Text(modelId)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(AppTheme.textPrimary(for: theme))
                    }
                    Text(probeResult.ok ? "\(probeResult.latencyMs)ms · \(probeResult.message)" : probeResult.message)
                        .font(.system(size: 11))
                        .foregroundStyle(tint)
                        .lineLimit(2)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(tint.opacity(theme == .dark ? 0.14 : 0.08))
                .clipShape(RoundedRectangle(cornerRadius: 7))
            }

            HStack(spacing: 8) {
                TextField(
                    "",
                    text: $customModelsDraft,
                    prompt: Text(t("ai.models.provider.add_model_placeholder"))
                        .foregroundStyle(AppTheme.searchPlaceholder(for: theme))
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
                .focused($focusedField, equals: .customModels)
                .onSubmit { addCustomModels() }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(AppTheme.pageBackground(for: theme))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                }

                let hasDraft = !customModelsDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button {
                    addCustomModels()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                        Text(t("ai.models.provider.add_model_button"))
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(
                        hasDraft
                            ? AppTheme.brand(for: accent, in: theme)
                            : AppTheme.textMuted(for: theme)
                    )
                    .padding(.horizontal, 11)
                    .frame(height: 32)
                    .background(AppTheme.pageBackground(for: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                    }
                }
                .buttonStyle(.plain)
                .disabled(!hasDraft)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(AppTheme.surface(for: theme))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
        }
    }

    private func modelCapsule(_ modelId: String) -> some View {
        let isEnabled = provider.catalog.enabledModels.contains(modelId)
        let testKey = "\(provider.id)::\(modelId)"
        let isTesting = viewModel.testingModelKeys.contains(testKey)
        let testResult = viewModel.modelTestByKey[testKey]
        let brand = AppTheme.brand(for: accent, in: theme)

        return HStack(spacing: 5) {
            Button {
                runMutation {
                    try await viewModel.toggleProviderModel(
                        providerId: provider.id,
                        modelId: modelId,
                        enabled: !isEnabled
                    )
                }
            } label: {
                HStack(spacing: 5) {
                    if isEnabled {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(brand)
                    }

                    Text(modelId)
                        .font(.system(size: 11.5, weight: isEnabled ? .semibold : .medium, design: .monospaced))
                        .foregroundStyle(isEnabled ? brand : AppTheme.textPrimary(for: theme))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isEnabled {
                if isTesting {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    if let testResult {
                        Circle()
                            .fill(testResult.ok ? AppTheme.statusSuccess(for: theme) : AppTheme.statusError(for: theme))
                            .frame(width: 6, height: 6)
                    }

                    Button {
                        probeModel(modelId)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(brand.opacity(0.85))
                            .frame(width: 14, height: 14)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(t("ai.models.provider.test_model"))
                }
            } else if let testResult {
                Circle()
                    .fill(testResult.ok ? AppTheme.statusSuccess(for: theme) : AppTheme.statusError(for: theme))
                    .frame(width: 6, height: 6)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(
            isEnabled
                ? brand.opacity(theme == .dark ? 0.20 : 0.11)
                : AppTheme.pageBackground(for: theme)
        )
        .clipShape(Capsule())
        .overlay {
            Capsule()
                .stroke(
                    isEnabled ? brand.opacity(0.45) : AppTheme.cardStroke(for: theme),
                    lineWidth: 0.75
                )
        }
        .contextMenu {
            if isEnabled {
                Button(t("ai.models.provider.test_model")) {
                    probeModel(modelId)
                }
            }
        }
        .help(
            testResult.map { $0.ok ? "\($0.latencyMs)ms · \($0.message)" : $0.message } ?? modelId
        )
    }

    private func probeModel(_ modelId: String) {
        lastProbedModelId = modelId
        let providerId = provider.id
        Task {
            _ = await viewModel.testProviderModel(providerId: providerId, modelId: modelId)
        }
    }

    private func configRow<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .frame(width: 100, alignment: .leading)
                .padding(.top, 7)

            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func compactActionButton(
        _ title: String,
        emphasized: Bool = false,
        destructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let foreground: Color = {
            if emphasized { return Color.white }
            if destructive { return AppTheme.statusError(for: theme) }
            return AppTheme.textPrimary(for: theme)
        }()
        let background: Color = {
            if emphasized { return AppTheme.brand(for: accent, in: theme) }
            return AppTheme.pageBackground(for: theme)
        }()

        return Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(foreground)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(background)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay {
                    if !emphasized {
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.75)
                    }
                }
        }
        .buttonStyle(.plain)
    }

    private func commitNameIfChanged() {
        let trimmed = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != provider.name else {
            nameDraft = provider.name
            return
        }
        runMutation {
            _ = try await viewModel.upsertProvider(id: provider.id, name: trimmed)
        }
    }

    private func commitEndpointIfChanged() {
        let trimmed = endpointDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != provider.endpoint else {
            endpointDraft = provider.endpoint
            return
        }
        runMutation {
            _ = try await viewModel.upsertProvider(id: provider.id, endpoint: trimmed)
        }
    }

    private func saveApiKeyIfPresent() {
        let trimmed = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        apiKeyDraft = ""
        revealedApiKey = nil
        isShowingApiKey = false
        let providerId = provider.id
        Task {
            do {
                try await viewModel.setApiKey(providerId: providerId, apiKey: trimmed)
                actionError = nil
            } catch {
                if apiKeyDraft.isEmpty {
                    apiKeyDraft = trimmed
                }
                actionError = error.localizedDescription
            }
        }
    }

    private func copyApiKey() {
        Task {
            do {
                if let key = try await viewModel.revealApiKey(providerId: provider.id), !key.isEmpty {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(key, forType: .string)
                    didCopyApiKey = true
                    try? await Task.sleep(for: .seconds(1.5))
                    didCopyApiKey = false
                }
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    private func toggleRevealApiKey() {
        if isShowingApiKey {
            isShowingApiKey = false
            revealedApiKey = nil
            return
        }
        Task {
            do {
                if let key = try await viewModel.revealApiKey(providerId: provider.id) {
                    revealedApiKey = key
                    isShowingApiKey = true
                }
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    private func clearApiKey() {
        runMutation {
            try await viewModel.clearApiKey(providerId: provider.id)
            apiKeyDraft = ""
            revealedApiKey = nil
            isShowingApiKey = false
        }
    }

    private func runConnectionTest() {
        Task {
            do {
                let trimmedEndpoint = endpointDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedEndpoint.isEmpty && trimmedEndpoint != provider.endpoint {
                    _ = try await viewModel.upsertProvider(id: provider.id, endpoint: trimmedEndpoint)
                }
                let trimmedKey = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedKey.isEmpty {
                    try await viewModel.setApiKey(providerId: provider.id, apiKey: trimmedKey)
                    apiKeyDraft = ""
                    revealedApiKey = nil
                    isShowingApiKey = false
                }
                actionError = nil
                _ = await viewModel.testProviderConnection(providerId: provider.id)
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    private func addCustomModels() {
        let trimmed = customModelsDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        runMutation {
            try await viewModel.addCustomModels(providerId: provider.id, rawModels: trimmed)
            customModelsDraft = ""
        }
    }

    private func runMutation(_ operation: @escaping @MainActor () async throws -> Void) {
        Task {
            do {
                try await operation()
                actionError = nil
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    private func t(_ key: String, _ arguments: CVarArg...) -> String {
        L10n.string(key, locale: locale, arguments: arguments)
    }
}
