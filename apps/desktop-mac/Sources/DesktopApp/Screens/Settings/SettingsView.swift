import AppKit
import SwiftUI

struct SettingsView: View {
    @Environment(\.locale) private var locale
    @State private var openDropdown: DropdownKind?
    @State private var targetedAgentRowTargetId: String?
    @State private var isTargetingAgentListEnd = false
    @State private var draggingAgentTargetId: String?
    @State private var isUpdateDetailPresented = false
    @Bindable var viewModel: SettingsViewModel

    var theme: DesktopThemeMode = .light
    var detectedTargetIds: [String] = []
    var routerSummaries: [String: MainViewModel.RouterTargetSummary] = [:]
    var onRefreshRouterSummary: (() async -> Void)? = nil
    var onOpenBackupsFolder: (() -> Void)? = nil
    var onEditCustomAgent: (String) -> Void = { _ in }

    private enum DropdownKind: Hashable {
        case accent
        case language
        case skillUpdateInterval
    }

    private struct DropdownOption: Identifiable, Hashable {
        let id: String
        let title: String
        let swatch: Color?
    }

    private struct AgentDragHandle: View {
        @State private var isHovered = false

        let theme: DesktopThemeMode
        let accent: DesktopAccentColor

        var body: some View {
            Group {
                if let image = ActionIcon.dragHandle.image(size: 14) {
                    Image(nsImage: image)
                        .renderingMode(.template)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 14, height: 14)
                } else {
                    Color.clear.frame(width: 14, height: 14)
                }
            }
            .foregroundStyle(isHovered ? AppTheme.brand(for: accent, in: theme) : AppTheme.textMuted(for: theme))
            .frame(width: 32, height: 32)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(
                        isHovered
                            ? AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.22 : 0.14)
                            : SettingsView.controlBackground(for: .pageBackground, theme: theme).opacity(0.7)
                    )
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(
                        isHovered
                            ? AppTheme.brand(for: accent, in: theme).opacity(0.45)
                            : AppTheme.cardBorder(for: theme),
                        lineWidth: 0.5
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 8))
            .onHover { isHovered = $0 }
        }
    }

    enum ControlSurfaceToken: Equatable {
        case pageBackground
    }

    private let controlColumnWidth: CGFloat = SettingsView.actionControlWidth
    private let dropdownControlWidth: CGFloat = SettingsView.actionControlWidth

    private var colorScheme: ColorScheme {
        theme == .dark ? .dark : .light
    }

    private var currentAccent: DesktopAccentColor {
        viewModel.currentAccent
    }

    private var currentLanguage: DesktopLanguage {
        viewModel.currentLanguage
    }

    private var agentRows: [SettingsViewModel.AgentDisplayRow] {
        viewModel.detectedAgentRows(detectedTargetIds: detectedTargetIds)
    }

    private var accentOptions: [DropdownOption] {
        DesktopAccentColor.allCases.map { accent in
            DropdownOption(
                id: accent.rawValue,
                title: t("settings.option.accent.\(accent.rawValue)"),
                swatch: AppTheme.brand(for: accent, in: theme)
            )
        }
    }

    private var languageOptions: [DropdownOption] {
        DesktopLanguage.allCases.map { language in
            DropdownOption(
                id: language.rawValue,
                title: t("settings.option.language.\(language.rawValue)"),
                swatch: nil
            )
        }
    }

    private var currentUpdateMode: UpdateAutomationMode {
        viewModel.updateSnapshot.preferences.mode
    }

    private var autoCheckUpdatesEnabled: Bool {
        currentUpdateMode != .manual
    }

    private var skillUpdateIntervalOptions: [DropdownOption] {
        [15, 30, 60, 180].map { minutes in
            DropdownOption(
                id: "\(minutes)",
                title: t("settings.option.skill_updates.interval.\(minutes)"),
                swatch: nil
            )
        }
    }

    private var skillSourceUpdatesSectionZIndex: Double {
        openDropdown == .skillUpdateInterval ? 20 : 0
    }

    private var appearanceSectionZIndex: Double {
        switch openDropdown {
        case .accent, .language:
            return 20
        default:
            return 0
        }
    }

    var body: some View {
        customContent
            .task { await viewModel.updater.check(trigger: .settingsOpened) }
            .sheet(isPresented: $isUpdateDetailPresented) {
                DesktopUpdateDetailView(viewModel: viewModel, theme: theme, onClose: { isUpdateDetailPresented = false })
                    .environment(\.locale, locale)
            }
    }

    private var customContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                settingsSection(
                    title: t("settings.section.appearance_display"),
                    rows: {
                        settingsRow(title: t("settings.row.theme.title"), description: t("settings.row.theme.description")) {
                            SkillFlowSegmentedControl(
                                selection: $viewModel.themeModeRawValue,
                                options: [
                                    .init(value: "light", title: t("settings.option.theme.light")),
                                    .init(value: "dark", title: t("settings.option.theme.dark")),
                                ],
                                theme: theme,
                                accent: currentAccent,
                                size: .regular
                            )
                            .frame(width: controlColumnWidth)
                        }

                        settingsRow(
                            title: t("settings.row.accent.title"),
                            description: t("settings.row.accent.description"),
                            elevated: openDropdown == .accent
                        ) {
                            dropdownControl(
                                kind: .accent,
                                selectionTitle: t("settings.option.accent.\(currentAccent.rawValue)"),
                                selectionSwatch: AppTheme.brand(for: currentAccent, in: theme),
                                options: accentOptions,
                                selectedId: viewModel.themeAccentRawValue,
                                onSelect: { viewModel.themeAccentRawValue = $0 }
                            )
                        }

                        settingsRow(
                            title: t("settings.row.language.title"),
                            description: t("settings.row.language.description"),
                            elevated: openDropdown == .language
                        ) {
                            dropdownControl(
                                kind: .language,
                                selectionTitle: t("settings.option.language.\(currentLanguage.rawValue)"),
                                selectionSwatch: nil,
                                options: languageOptions,
                                selectedId: viewModel.desktopLanguageRawValue,
                                onSelect: { viewModel.desktopLanguageRawValue = $0 }
                            )
                        }

                        settingsRow(title: t("settings.row.home_card_density.title"), description: t("settings.row.home_card_density.description")) {
                            SkillFlowSegmentedControl(
                                selection: $viewModel.homeCardDensityRawValue,
                                options: [
                                    .init(value: DesktopCardDensity.comfortable.rawValue, title: t("settings.option.card_density.comfortable")),
                                    .init(value: DesktopCardDensity.compact.rawValue, title: t("settings.option.card_density.compact")),
                                ],
                                theme: theme,
                                accent: currentAccent,
                                size: .regular
                            )
                            .frame(width: controlColumnWidth)
                        }

                        settingsRow(title: t("settings.row.menu_card_density.title"), description: t("settings.row.menu_card_density.description")) {
                            SkillFlowSegmentedControl(
                                selection: $viewModel.menuCardDensityRawValue,
                                options: [
                                    .init(value: DesktopCardDensity.comfortable.rawValue, title: t("settings.option.card_density.comfortable")),
                                    .init(value: DesktopCardDensity.compact.rawValue, title: t("settings.option.card_density.compact")),
                                ],
                                theme: theme,
                                accent: currentAccent,
                                size: .regular
                            )
                            .frame(width: controlColumnWidth)
                        }
                    }
                )
                .zIndex(appearanceSectionZIndex)

                settingsSection(
                    title: t("settings.section.agent_display"),
                    description: t("settings.section.agent_display.description"),
                    rows: {
                        agentDisplayRows
                    }
                )

                settingsSection(
                    title: t("settings.section.skill_sync_updates"),
                    rows: {
                        settingsRow(
                            title: t("settings.row.deployment_strategy.title"),
                            description: t("settings.row.deployment_strategy.description")
                        ) {
                            SkillFlowSegmentedControl(
                                selection: $viewModel.globalDeploymentStrategy,
                                options: [
                                    .init(value: "symlink", title: t("settings.option.deployment_strategy.symlink")),
                                    .init(value: "copy", title: t("settings.option.deployment_strategy.copy")),
                                ],
                                theme: theme,
                                accent: currentAccent,
                                size: .regular
                            )
                            .frame(width: controlColumnWidth)
                        }

                        settingsRow(
                            title: t("settings.row.skill_updates.enabled.title"),
                            description: t("settings.row.skill_updates.enabled.description")
                        ) {
                            Toggle(t("settings.row.skill_updates.enabled.title"), isOn: $viewModel.skillUpdateEnabled)
                                .toggleStyle(SkillFlowSwitchToggleStyle(theme: theme, accent: currentAccent))
                        }

                        if viewModel.skillUpdateEnabled {
                            settingsRow(
                                title: t("settings.row.skill_updates.mode.title"),
                                description: t("settings.row.skill_updates.mode.description")
                            ) {
                                SkillFlowSegmentedControl(
                                    selection: $viewModel.skillUpdateMode,
                                    options: [
                                        .init(value: "check-only", title: t("settings.option.skill_updates.check_only")),
                                        .init(value: "safe-auto-update", title: t("settings.option.skill_updates.safe_auto_update")),
                                    ],
                                    theme: theme,
                                    accent: currentAccent,
                                    size: .regular
                                )
                                .frame(width: controlColumnWidth)
                            }

                            settingsRow(
                                title: t("settings.row.skill_updates.interval.title"),
                                description: t("settings.row.skill_updates.interval.description"),
                                elevated: openDropdown == .skillUpdateInterval
                            ) {
                                dropdownControl(
                                    kind: .skillUpdateInterval,
                                    selectionTitle: t("settings.option.skill_updates.interval.\(viewModel.skillUpdateIntervalMinutes)"),
                                    selectionSwatch: nil,
                                    options: skillUpdateIntervalOptions,
                                    selectedId: "\(viewModel.skillUpdateIntervalMinutes)",
                                    width: controlColumnWidth,
                                    onSelect: { selected in
                                        if let value = Int(selected) {
                                            viewModel.skillUpdateIntervalMinutes = value
                                        }
                                    }
                                )
                            }
                        }

                        HStack(alignment: .center, spacing: 8) {
                            Image(systemName: "checkmark.shield.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(AppTheme.statusSuccess(for: theme))
                            Text(t("settings.row.skill_updates.protection.description"))
                                .font(.system(size: 11, weight: .regular))
                                .foregroundStyle(AppTheme.textMuted(for: theme))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            if let onOpenBackupsFolder {
                                Button(action: onOpenBackupsFolder) {
                                    HStack(spacing: 4) {
                                        Text(t("settings.row.skill_updates.open_backups"))
                                            .font(.system(size: 11, weight: .semibold))
                                        Image(systemName: "arrow.up.forward.square")
                                            .font(.system(size: 10, weight: .semibold))
                                    }
                                    .foregroundStyle(AppTheme.brand(for: currentAccent, in: theme))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.top, 2)
                    }
                )
                .zIndex(skillSourceUpdatesSectionZIndex)

                settingsSection(
                    title: t("settings.section.skill_router"),
                    rows: {
                        settingsRow(
                            title: t("settings.row.skill_router.enabled.title"),
                            description: t("settings.row.skill_router.enabled.description")
                        ) {
                            Toggle(t("settings.row.skill_router.enabled.title"), isOn: $viewModel.skillRouterEnabled)
                                .toggleStyle(SkillFlowSwitchToggleStyle(theme: theme, accent: currentAccent))
                        }

                        if viewModel.skillRouterEnabled {
                            routerSavingsSummaryStrip
                                .task(id: "\(viewModel.skillRouterEnabled):\(viewModel.skillRouterBudget)") {
                                    await onRefreshRouterSummary?()
                                }

                            settingsRow(
                                title: t("settings.row.skill_router.budget.title"),
                                description: t("settings.row.skill_router.budget.description")
                            ) {
                                VStack(alignment: .trailing, spacing: 6) {
                                    routerBudgetPresetBar
                                    routerTokenBudgetControl
                                }
                            }
                        }
                    }
                )

                settingsSection(
                    title: t("settings.section.icloud_sync"),
                    rows: {
                        settingsRow(
                            title: t("settings.row.icloud_sync.title"),
                            description: viewModel.iCloudSyncStatusDescription(locale: locale),
                            controlWidth: viewModel.iCloudSyncEnabled ? 196 : controlColumnWidth
                        ) {
                            HStack(spacing: 10) {
                                if viewModel.iCloudSyncEnabled {
                                    Button {
                                        Task { await viewModel.syncICloudNow() }
                                    } label: {
                                        Group {
                                            if viewModel.iCloudSyncStatus == .syncing {
                                                ProgressView()
                                                    .controlSize(.mini)
                                            } else {
                                                Text(t("settings.action.sync_now"))
                                                    .font(.system(size: 11.5, weight: .semibold))
                                                    .lineLimit(1)
                                            }
                                        }
                                        .foregroundStyle(
                                            viewModel.canSyncICloudNow
                                                ? AppTheme.brand(for: currentAccent, in: theme)
                                                : AppTheme.textMuted(for: theme)
                                        )
                                        .padding(.horizontal, 10)
                                        .frame(height: 28)
                                        .background(SettingsView.controlBackground(for: .pageBackground, theme: theme))
                                        .clipShape(RoundedRectangle(cornerRadius: 7))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 7)
                                                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(!viewModel.canSyncICloudNow)
                                    .opacity(viewModel.canSyncICloudNow ? 1 : 0.65)
                                }

                                Toggle(t("settings.row.icloud_sync.title"), isOn: Binding(
                                    get: { viewModel.iCloudSyncEnabled },
                                    set: { enabled in
                                        Task { await viewModel.setICloudSyncEnabled(enabled) }
                                    }
                                ))
                                .toggleStyle(SkillFlowSwitchToggleStyle(theme: theme, accent: currentAccent))
                            }
                        }
                    }
                )

                settingsSection(
                    title: t("settings.section.app_and_maintenance"),
                    rows: {
                        HStack(alignment: .center, spacing: 16) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(alignment: .center, spacing: 7) {
                                    Text(t("settings.row.app_version.title"))
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(AppTheme.textPrimary(for: theme))

                                    Text("v\(viewModel.currentVersion)")
                                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(Self.controlBackground(for: .pageBackground, theme: theme))
                                        .clipShape(RoundedRectangle(cornerRadius: 5))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 5)
                                                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                                        }

                                    Button {
                                        viewModel.openReleasePage()
                                    } label: {
                                        HStack(spacing: 3) {
                                            Text("Releases")
                                                .font(.system(size: 11, weight: .medium))
                                            Image(systemName: "arrow.up.forward.square")
                                                .font(.system(size: 10, weight: .medium))
                                        }
                                        .foregroundStyle(AppTheme.brand(for: currentAccent, in: theme))
                                    }
                                    .buttonStyle(.plain)
                                    .help(t("settings.row.open_releases.description"))
                                }

                                Text(updateStatusDescription)
                                    .font(.system(size: 11, weight: updateStatusIsHighlighted ? .medium : .regular))
                                    .foregroundStyle(updateStatusColor)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            HStack {
                                Spacer(minLength: 0)
                                updateActionControl
                            }
                            .frame(width: controlColumnWidth, alignment: .trailing)
                        }

                        settingsRow(
                            title: t("settings.row.auto_check_updates.title"),
                            description: t("settings.row.auto_check_updates.description")
                        ) {
                            Toggle(t("settings.row.auto_check_updates.title"), isOn: Binding(
                                get: { autoCheckUpdatesEnabled },
                                set: { enabled in
                                    setAutoCheckUpdatesEnabled(enabled)
                                }
                            ))
                            .toggleStyle(SkillFlowSwitchToggleStyle(theme: theme, accent: currentAccent))
                        }

                        if viewModel.updateSnapshot.isBadgeDismissed && viewModel.updateSnapshot.isActive {
                            HStack(spacing: 8) {
                                Image(systemName: "eye.slash")
                                Text(t("settings.update.badge_hidden"))
                                Spacer()
                                Button {
                                    viewModel.updater.setHeaderBadgeDismissed(false)
                                } label: {
                                    Text(t("settings.action.show_again"))
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(AppTheme.brand(for: currentAccent, in: theme))
                                        .padding(.horizontal, 10)
                                        .frame(height: 26)
                                        .background(Self.controlBackground(for: .pageBackground, theme: theme))
                                        .clipShape(RoundedRectangle(cornerRadius: 7))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 7)
                                                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                            .font(.system(size: 11))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                        }

                        settingsRow(title: t("settings.row.launch_at_login.title"), description: t("settings.row.launch_at_login.description")) {
                            Toggle(t("settings.row.launch_at_login.title"), isOn: $viewModel.autoLaunch)
                                .toggleStyle(SkillFlowSwitchToggleStyle(theme: theme, accent: currentAccent))
                        }

                        settingsRow(title: t("settings.row.clear_cache.title"), description: t("settings.row.clear_cache.description")) {
                            settingsActionButton(t("settings.action.clear_cache")) {
                                viewModel.clearMetadataCache()
                            }
                        }

                        settingsRow(title: t("settings.row.reset_configuration.title"), description: t("settings.row.reset_configuration.description")) {
                            settingsActionButton(t("settings.action.reset_configuration")) {
                                viewModel.resetConfiguration()
                            }
                        }
                    }
                )
            }
        }
        .frame(maxWidth: 900, alignment: .leading)
        .environment(\.colorScheme, colorScheme)
    }

    private func t(_ key: String, _ arguments: CVarArg...) -> String {
        L10n.string(key, locale: locale, arguments: arguments)
    }

    private var updatePhase: UpdatePhase {
        viewModel.updateSnapshot.phase
    }

    @ViewBuilder
    private var updateActionControl: some View {
        switch updatePhase {
        case .checking, .installing, .restarting:
            settingsActionLoadingIndicator()
        case let .preparing(_, step):
            settingsActionProgressButton(
                updateProgressButtonTitle(for: step),
                progress: step.progressFraction
            ) {
                isUpdateDetailPresented = true
            }
        case let .available(_, installability):
            if case .manualOnly = installability {
                settingsActionButton(DesktopUpdateDetailView.openReleasesButtonTitle(locale: locale)) {
                    viewModel.updater.openReleasePage()
                }
            } else {
                settingsActionButton(t("settings.action.download_update")) {
                    Task { await viewModel.updater.download() }
                }
            }
        case let .readyToInstall(_, installability, gate):
            switch gate {
            case .waitingForIdle:
                settingsActionButton(t("settings.action.cancel_waiting")) {
                    viewModel.updater.cancelPendingRestart()
                }
            case .blockedByOperation:
                settingsActionButton(t("settings.action.view_update_details")) {
                    isUpdateDetailPresented = true
                }
            case .ready:
                if case .manualOnly = installability {
                    settingsActionButton(DesktopUpdateDetailView.openReleasesButtonTitle(locale: locale)) {
                        viewModel.updater.openReleasePage()
                    }
                } else {
                    settingsActionButton(t("settings.action.restart_update")) {
                        Task { await viewModel.updater.install(mode: .whenIdle) }
                    }
                }
            }
        case let .failed(failure):
            settingsActionButton(
                failure.stage == .check ? t("settings.action.retry_check") : t("settings.action.view_update_details")
            ) {
                if failure.stage == .check {
                    Task { await viewModel.updater.check(trigger: .manual) }
                } else {
                    isUpdateDetailPresented = true
                }
            }
        default:
            settingsActionButton(t("settings.action.check_updates")) {
                Task { await viewModel.updater.check(trigger: .manual) }
            }
        }
    }

    private func setAutoCheckUpdatesEnabled(_ enabled: Bool) {
        var preferences = viewModel.updateSnapshot.preferences
        preferences.mode = enabled ? .checkAndNotify : .manual
        viewModel.updater.updatePreferences(preferences)
    }

    private var updateStatusIsHighlighted: Bool {
        switch updatePhase {
        case .available, .readyToInstall:
            return true
        default:
            return false
        }
    }

    private var updateStatusColor: Color {
        switch updatePhase {
        case .available, .readyToInstall:
            return AppTheme.brand(for: currentAccent, in: theme)
        case .failed:
            return AppTheme.statusWarning(for: theme)
        default:
            return AppTheme.textMuted(for: theme)
        }
    }

    private func updateProgressButtonTitle(for step: PrepareStep) -> String {
        Self.updateProgressButtonTitle(for: step, locale: locale)
    }

    static func updateProgressButtonTitle(for step: PrepareStep, locale: Locale) -> String {
        switch step {
        case .downloading:
            return "\(Int(step.progressFraction * 100))%"
        case let .retrying(attempt, maxAttempts):
            return "\(attempt)/\(maxAttempts)"
        case .verifyingChecksum:
            return L10n.string("settings.update.stage.checksum", locale: locale)
        case .unpacking:
            return L10n.string("settings.update.stage.unpacking", locale: locale)
        case .verifyingSignature:
            return L10n.string("settings.update.stage.signature", locale: locale)
        }
    }

    private func updateProgressTitle(for step: PrepareStep) -> String {
        Self.updateProgressTitle(for: step, locale: locale)
    }

    static func updateProgressTitle(for step: PrepareStep, locale: Locale) -> String {
        switch step {
        case let .downloading(receivedBytes, totalBytes, _):
            let percent = "\(Int(step.progressFraction * 100))%"
            return L10n.string(
                "settings.update.progress.short",
                locale: locale,
                arguments: [percent, formatBytes(receivedBytes), formatBytes(totalBytes ?? 0)]
            )
        case let .retrying(attempt, maxAttempts):
            return L10n.string(
                "settings.update.progress.reconnecting",
                locale: locale,
                arguments: [attempt, maxAttempts]
            )
        case .verifyingChecksum:
            return L10n.string("settings.update.stage.checksum", locale: locale)
        case .unpacking:
            return L10n.string("settings.update.stage.unpacking", locale: locale)
        case .verifyingSignature:
            return L10n.string("settings.update.stage.signature", locale: locale)
        }
    }

    private var updateStatusDescription: String {
        switch updatePhase {
        case .idle:
            return t("settings.row.check_updates.description.idle")
        case .sourceBuild:
            return t("settings.row.check_updates.description.source_build")
        case .checking:
            return t("settings.row.check_updates.description.checking")
        case let .upToDate(checkedAt):
            return DesktopUpdateDetailView.upToDateStatusText(
                currentVersion: viewModel.currentVersion,
                checkedAt: checkedAt,
                locale: locale
            )
        case let .newerLocalBuild(version, _):
            return t("settings.row.check_updates.description.newer_local", version)
        case let .available(release, installability):
            return installabilityDescription(installability, version: release.version)
        case let .preparing(_, step):
            return updateProgressTitle(for: step)
        case let .readyToInstall(release, installability, gate):
            let base = t("settings.row.check_updates.description.ready", release.version)
            return gateDescription(gate, installability: installability, fallback: base)
        case .installing:
            return t("settings.row.check_updates.description.installing")
        case .restarting:
            return t("settings.row.check_updates.description.restarting")
        case let .failed(failure):
            switch failure.stage {
            case .check:
                return t("settings.row.check_updates.description.failed")
            case .download:
                return t("settings.row.check_updates.description.download_failed")
            case .install:
                return t("settings.row.check_updates.description.install_failed")
            }
        }
    }

    private func installabilityDescription(_ installability: Installability, version: String) -> String {
        switch installability {
        case .automatic:
            return t("settings.row.check_updates.description.available", version)
        case .requiresAdmin:
            return t("settings.update.installability.requires_admin")
        case let .manualOnly(reason):
            return t("settings.update.installability.manual_only.\(reason.rawValue)")
        }
    }

    private func gateDescription(_ gate: RestartGate, installability: Installability, fallback: String) -> String {
        switch gate {
        case .ready:
            return fallback
        case .blockedByOperation:
            return t("settings.row.check_updates.description.blocked")
        case .waitingForIdle:
            return t("settings.update.waiting_for_idle")
        }
    }

    private static func formatBytes(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "-" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    @ViewBuilder
    private var agentDisplayRows: some View {
        if agentRows.isEmpty {
            Text(t("settings.agent_display.empty"))
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(AppTheme.textMuted(for: theme))
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(agentRows) { row in
                    agentDisplayRow(row)
                }

                Text(t("settings.agent_display.footer"))
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .dropDestination(for: String.self) { items, _ in
                        guard let sourceId = items.first else {
                            return false
                        }
                        moveAgentIfNeeded(sourceId: sourceId, destinationIndex: agentRows.count)
                        return true
                    } isTargeted: { isTargeted in
                        isTargetingAgentListEnd = isTargeted
                    }
                    .overlay(alignment: .top) {
                        if isTargetingAgentListEnd {
                            agentInsertIndicator
                        }
                    }
            }
        }
    }

    private func settingsSection<Rows: View>(
        title: String,
        description: String? = nil,
        @ViewBuilder headerTrailing: () -> some View = { EmptyView() },
        @ViewBuilder rows: () -> Rows
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Text(title)
                    .font(.system(size: 11, weight: .bold))
                    .textCase(.uppercase)
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                Spacer(minLength: 0)
                headerTrailing()
            }
            if let description {
                Text(description)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
            }
            rows()
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .fill(AppTheme.surface(for: theme))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private func settingsRow<Control: View>(
        title: String,
        description: String,
        elevated: Bool = false,
        controlWidth: CGFloat? = nil,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                Text(description)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack {
                Spacer(minLength: 0)
                control()
            }
            .frame(width: controlWidth ?? controlColumnWidth, alignment: .trailing)
        }
        .zIndex(Self.rowZIndex(isElevated: elevated))
    }

    private func agentDisplayRow(_ row: SettingsViewModel.AgentDisplayRow) -> some View {
        let contentOpacity = row.isVisible ? 1.0 : 0.45
        let backgroundOpacity = row.isVisible ? 1.0 : 0.55
        let isDragging = draggingAgentTargetId == row.targetId

        return HStack(alignment: .center, spacing: 12) {
            AgentDragHandle(theme: theme, accent: currentAccent)
                .onDrag {
                    withAnimation(.easeOut(duration: 0.14)) {
                        draggingAgentTargetId = row.targetId
                    }
                    return NSItemProvider(object: NSString(string: row.targetId))
                } preview: {
                    settingsAgentDragPreview(row: row)
                }
                .scaleEffect(isDragging ? 1.08 : 1)
                .opacity(contentOpacity)

            settingsAgentIcon(targetId: row.targetId, fallbackText: row.shortLabel)
                .opacity(contentOpacity)

            VStack(alignment: .leading, spacing: 3) {
                Text(row.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(row.mountPath)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(contentOpacity)

            if !row.isBuiltIn {
                HStack(spacing: 8) {
                    Button(t("settings.action.edit")) {
                        onEditCustomAgent(row.targetId)
                    }
                    .buttonStyle(.plain)

                    Button(t("settings.action.delete")) {
                        viewModel.deleteCustomAgent(id: row.targetId)
                    }
                    .buttonStyle(.plain)
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AppTheme.brand(for: currentAccent, in: theme))
            }

            Toggle(row.title, isOn: Binding(
                get: { row.isVisible },
                set: { viewModel.setAgentVisibility(targetId: row.targetId, isVisible: $0) }
            ))
            .toggleStyle(SkillFlowSwitchToggleStyle(theme: theme, accent: currentAccent))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Self.controlBackground(for: .pageBackground, theme: theme))
                .opacity(backgroundOpacity)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                .opacity(backgroundOpacity)
        }
        .scaleEffect(isDragging ? 0.985 : 1)
        .opacity(isDragging ? 0.62 : 1)
        .shadow(
            color: isDragging ? AppTheme.brand(for: currentAccent, in: theme).opacity(0.22) : .clear,
            radius: isDragging ? 12 : 0,
            y: isDragging ? 5 : 0
        )
        .animation(.easeOut(duration: 0.14), value: isDragging)
        .dropDestination(for: String.self) { items, _ in
            guard let sourceId = items.first,
                  let destinationIndex = agentRows.firstIndex(where: { $0.targetId == row.targetId })
            else {
                return false
            }
            moveAgentIfNeeded(sourceId: sourceId, destinationIndex: destinationIndex)
            return true
        } isTargeted: { isTargeted in
            targetedAgentRowTargetId = isTargeted ? row.targetId : (targetedAgentRowTargetId == row.targetId ? nil : targetedAgentRowTargetId)
            if isTargeted {
                isTargetingAgentListEnd = false
            }
        }
        .overlay(alignment: .top) {
            if targetedAgentRowTargetId == row.targetId {
                agentInsertIndicator
            }
        }
    }

    private var agentInsertIndicator: some View {
        Rectangle()
            .fill(AppTheme.brand(for: currentAccent, in: theme))
            .frame(height: 2)
            .padding(.horizontal, 8)
    }

    @ViewBuilder
    private func settingsAgentIcon(targetId: String, fallbackText: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        let foreground = AppTheme.textPrimary(for: theme)

        ZStack {
            shape
                .fill(Self.controlBackground(for: .pageBackground, theme: theme))

            if let asset = AgentIconLibrary.renderAsset(
                for: targetId,
                foreground: NSColor(foreground),
                cropToVisibleBounds: true
            ) {
                Image(nsImage: asset.image)
                    .renderingMode(asset.usesTemplateRendering ? .template : .original)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .foregroundStyle(foreground)
                    .padding(6)
            } else {
                Text(fallbackText)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(foreground)
            }
        }
        .frame(width: 28, height: 28)
        .clipShape(shape)
        .overlay {
            shape
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private func settingsAgentDragPreview(row: SettingsViewModel.AgentDisplayRow) -> some View {
        HStack(spacing: 10) {
            settingsAgentIcon(targetId: row.targetId, fallbackText: row.shortLabel)

            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .lineLimit(1)
                Text(row.mountPath)
                    .font(.system(size: 10, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Self.controlBackground(for: .pageBackground, theme: theme))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private func moveAgentIfNeeded(sourceId: String, destinationIndex: Int) {
        defer {
            withAnimation(.easeOut(duration: 0.14)) {
                draggingAgentTargetId = nil
            }
        }

        guard let sourceIndex = agentRows.firstIndex(where: { $0.targetId == sourceId }) else {
            return
        }

        let adjustedDestination = sourceIndex < destinationIndex ? destinationIndex + 1 : destinationIndex
        viewModel.moveAgents(
            from: IndexSet(integer: sourceIndex),
            to: min(adjustedDestination, agentRows.count),
            detectedTargetIds: detectedTargetIds
        )
    }

    private var routerSavingsSummaryStrip: some View {
        let activeRouted = routerSummaries.values.filter { $0.mode == "router" }
        let routedCount = activeRouted.reduce(0) { $0 + $1.routedCount }
        let directTokens = activeRouted.reduce(0) { $0 + $1.directEstimatedTokens }
        let usedTokens = activeRouted.reduce(0) { $0 + $1.usedTokens }
        let savedTokens = max(0, directTokens - usedTokens)

        return HStack(spacing: 8) {
            Image(systemName: routedCount > 0 ? "sparkles" : "info.circle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(routedCount > 0 ? AppTheme.statusSuccess(for: theme) : AppTheme.textMuted(for: theme))
            if routedCount > 0 {
                Text(
                    t(
                        "settings.row.skill_router.savings_summary",
                        routedCount,
                        Self.formattedInt(savedTokens),
                        Self.formattedInt(directTokens),
                        Self.formattedInt(usedTokens)
                    )
                )
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
            } else {
                Text(t("settings.row.skill_router.savings_idle"))
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Self.controlBackground(for: .pageBackground, theme: theme))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private var routerBudgetPresetBar: some View {
        let presets: [(Int, String)] = [
            (512, t("settings.option.skill_router.preset.compact")),
            (1024, t("settings.option.skill_router.preset.balanced")),
            (2048, t("settings.option.skill_router.preset.generous")),
        ]
        return HStack(spacing: 4) {
            ForEach(presets, id: \.0) { value, label in
                let isSelected = viewModel.skillRouterBudget == value
                Button {
                    viewModel.skillRouterBudget = value
                } label: {
                    Text(label)
                        .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(
                            isSelected
                                ? AppTheme.brand(for: currentAccent, in: theme)
                                : AppTheme.textMuted(for: theme)
                        )
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .background(
                            isSelected
                                ? AppTheme.brand(for: currentAccent, in: theme).opacity(theme == .dark ? 0.22 : 0.14)
                                : Self.controlBackground(for: .pageBackground, theme: theme)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(
                                    isSelected
                                        ? AppTheme.brand(for: currentAccent, in: theme).opacity(0.42)
                                        : AppTheme.cardBorder(for: theme),
                                    lineWidth: 0.5
                                )
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: controlColumnWidth)
    }

    private static let decimalNumberFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter
    }()

    private static func formattedInt(_ value: Int) -> String {
        decimalNumberFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    private var routerTokenBudgetControl: some View {
        let minBudget = 128
        let maxBudget = 16384
        let step = 128
        return HStack(spacing: 0) {
            Button {
                viewModel.skillRouterBudget = max(minBudget, viewModel.skillRouterBudget - step)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(
                        viewModel.skillRouterBudget > minBudget
                            ? AppTheme.textPrimary(for: theme)
                            : AppTheme.textMuted(for: theme).opacity(0.45)
                    )
                    .frame(width: 30, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(viewModel.skillRouterBudget <= minBudget)

            Rectangle()
                .fill(AppTheme.cardBorder(for: theme))
                .frame(width: 0.5, height: 18)

            Text("\(viewModel.skillRouterBudget)")
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textPrimary(for: theme))
                .frame(maxWidth: .infinity, alignment: .center)

            Rectangle()
                .fill(AppTheme.cardBorder(for: theme))
                .frame(width: 0.5, height: 18)

            Button {
                viewModel.skillRouterBudget = min(maxBudget, viewModel.skillRouterBudget + step)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(
                        viewModel.skillRouterBudget < maxBudget
                            ? AppTheme.textPrimary(for: theme)
                            : AppTheme.textMuted(for: theme).opacity(0.45)
                    )
                    .frame(width: 30, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(viewModel.skillRouterBudget >= maxBudget)
        }
        .frame(width: controlColumnWidth, height: 32)
        .background(Self.controlBackground(for: .pageBackground, theme: theme))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private func settingsActionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.brand(for: currentAccent, in: theme))
                .frame(width: controlColumnWidth, height: Self.actionControlHeight)
                .background(Self.controlBackground(for: .pageBackground, theme: theme))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                }
                .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .desktopMotionButton(kind: .primary, theme: theme, accent: currentAccent, isEnabled: true)
    }

    private func settingsActionProgressButton(
        _ title: String,
        progress: Double,
        action: @escaping () -> Void
    ) -> some View {
        let clampedProgress = min(max(progress, 0), 1)
        return Button(action: action) {
            ZStack(alignment: .leading) {
                Self.controlBackground(for: .pageBackground, theme: theme)
                Rectangle()
                    .fill(AppTheme.brand(for: currentAccent, in: theme).opacity(theme == .dark ? 0.28 : 0.18))
                    .frame(width: controlColumnWidth * clampedProgress)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.brand(for: currentAccent, in: theme))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 8)
                    .frame(width: controlColumnWidth, height: Self.actionControlHeight)
            }
            .frame(width: controlColumnWidth, height: Self.actionControlHeight)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .desktopMotionButton(kind: .primary, theme: theme, accent: currentAccent, isEnabled: true)
    }

    private func settingsActionLoadingIndicator() -> some View {
        HStack {
            Spacer(minLength: 0)
            ProgressView()
                .controlSize(.small)
            Spacer(minLength: 0)
        }
        .frame(width: controlColumnWidth, height: Self.actionControlHeight)
        .background(Self.controlBackground(for: .pageBackground, theme: theme))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    @ViewBuilder
    private func dropdownControl(
        kind: DropdownKind,
        selectionTitle: String,
        selectionSwatch: Color?,
        options: [DropdownOption],
        selectedId: String,
        width: CGFloat? = nil,
        onSelect: @escaping (String) -> Void
    ) -> some View {
        let resolvedWidth = width ?? dropdownControlWidth
        Button {
            openDropdown = openDropdown == kind ? nil : kind
        } label: {
            HStack(spacing: 8) {
                if let selectionSwatch {
                    Circle()
                        .fill(selectionSwatch)
                        .frame(width: 10, height: 10)
                }

                Text(selectionTitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .lineLimit(1)

                Spacer(minLength: 8)

                Image(systemName: openDropdown == kind ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
            }
            .padding(.horizontal, 10)
            .frame(width: resolvedWidth, height: 32, alignment: .leading)
            .background(Self.controlBackground(for: .pageBackground, theme: theme))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
            }
        }
        .buttonStyle(.plain)
        .desktopMotionButton(
            kind: .primary,
            theme: theme,
            accent: currentAccent,
            isEnabled: true,
            isActive: openDropdown == kind
        )
        .overlay(alignment: .topTrailing) {
            if openDropdown == kind {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(options) { option in
                        Button {
                            onSelect(option.id)
                            openDropdown = nil
                        } label: {
                            HStack(spacing: 8) {
                                if let swatch = option.swatch {
                                    Circle()
                                        .fill(swatch)
                                        .frame(width: 10, height: 10)
                                }

                                Text(option.title)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                                    .lineLimit(1)

                                Spacer(minLength: 8)

                                if option.id == selectedId {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(AppTheme.brand(for: currentAccent, in: theme))
                                }
                            }
                            .padding(.horizontal, 10)
                            .frame(width: resolvedWidth, height: 30, alignment: .leading)
                            .background(option.id == selectedId ? AppTheme.toolbarButtonBackground(for: theme) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .desktopMotionButton(
                            kind: .subtle,
                            theme: theme,
                            accent: currentAccent,
                            isEnabled: true,
                            isActive: option.id == selectedId
                        )
                    }
                }
                .padding(6)
                .background(Self.controlBackground(for: .pageBackground, theme: theme))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                }
                .offset(y: 38)
            }
        }
        .frame(width: resolvedWidth, alignment: .trailing)
        .zIndex(openDropdown == kind ? 10 : 0)
    }

    static func rowZIndex(isElevated: Bool) -> Double {
        isElevated ? 30 : 0
    }

    static let actionControlWidth: CGFloat = 168
    static let actionControlHeight: CGFloat = 32

    static func controlBackground(for token: ControlSurfaceToken, theme: DesktopThemeMode) -> Color {
        switch token {
        case .pageBackground:
            return AppTheme.pageBackground(for: theme)
        }
    }
}

struct EditCustomAgentSheet: View {
    let title: String
    @Binding var draft: SettingsViewModel.CustomAgentDraft
    let errors: [String: String]
    let theme: DesktopThemeMode
    let globalPathExample: String
    let projectPathExample: String
    let t: (String) -> String
    let onCancel: () -> Void
    let onSave: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary(for: theme))

            customAgentFieldRow(
                label: t("settings.custom_agents.name_label"),
                text: $draft.name,
                prompt: t("settings.custom_agents.name_example")
            )
            validationText(errors["name"])

            customAgentFieldRow(
                label: t("settings.custom_agents.global_path_label"),
                text: $draft.globalPath,
                prompt: globalPathExample
            )
            validationText(errors["globalPath"])

            customAgentFieldRow(
                label: t("settings.custom_agents.project_path_label"),
                text: $draft.projectPathTemplate,
                prompt: projectPathExample
            )
            Text(t("settings.custom_agents.project_path_hint"))
                .font(.system(size: 12))
                .foregroundStyle(AppTheme.textMuted(for: theme))
            validationText(errors["projectPathTemplate"])

            HStack {
                Spacer()
                Button(t("settings.action.cancel")) {
                    onCancel()
                }
                Button(t("settings.action.save")) {
                    onSave()
                }
            }
        }
        .padding(20)
        .frame(minWidth: 560, alignment: .topLeading)
        .background(AppTheme.pageBackground(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    @ViewBuilder
    private func validationText(_ message: String?) -> some View {
        if let message {
            Text(t(message))
                .font(.system(size: 11))
                .foregroundStyle(.red)
        }
    }

    private func customAgentFieldRow(
        label: String,
        text: Binding<String>,
        prompt: String
    ) -> some View {
        HStack(alignment: .center, spacing: 16) {
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
                .frame(width: 96, alignment: .leading)

            TextField(
                "",
                text: text,
                prompt: Text(prompt).foregroundStyle(AppTheme.textMuted(for: theme))
            )
            .textFieldStyle(.plain)
            .padding(.horizontal, 10)
            .frame(height: SettingsView.actionControlHeight)
            .background(AppTheme.surface(for: theme))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
            }
        }
    }
}
