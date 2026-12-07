import AppKit
import SwiftUI

enum AgentCopyDialogMode: Equatable {
    case exportFromSelected(agentId: String)
    case importIntoSelected(agentId: String)

    var anchorAgentId: String {
        switch self {
        case .exportFromSelected(let agentId), .importIntoSelected(let agentId):
            return agentId
        }
    }
}

struct HomeAgentContextBar: View {
    let agentId: String
    let agentLabel: String
    let groupCount: Int
    let summary: MainViewModel.AgentEffectiveSummary?
    let routerSummary: MainViewModel.RouterTargetSummary?
    let isLoading: Bool
    let canExportConfiguration: Bool
    let canImportConfiguration: Bool
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let locale: Locale
    let onExportConfiguration: () -> Void
    let onImportConfiguration: () -> Void
    let onClearFilter: () -> Void

    @State private var isSkillsExpanded = false

    private var effectiveGroupCount: Int {
        summary?.groupCount ?? groupCount
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                agentIconTile

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(agentLabel)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary(for: theme))
                            .lineLimit(1)

                        if let routerSummary, routerSummary.mode == "router" {
                            Text(t("home.agent_bar.router_badge", Self.formattedNumber(routerSummary.usedTokens)))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(AppTheme.statusSuccess(for: theme))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(AppTheme.statusSuccess(for: theme).opacity(theme == .dark ? 0.22 : 0.14))
                                .clipShape(Capsule())
                        }
                    }

                    if let summary {
                        if summary.groupCount == 0 {
                            Text(t("home.agent_bar.empty"))
                                .font(.system(size: 11, weight: .regular))
                                .foregroundStyle(AppTheme.textMuted(for: theme))
                        } else {
                            HStack(spacing: 5) {
                                Text(t("home.agent_bar.counts", summary.groupCount, summary.skillCount))
                                    .font(.system(size: 11, weight: .regular))
                                    .foregroundStyle(AppTheme.textMuted(for: theme))

                                if let routerSummary, routerSummary.mode == "router", routerSummary.savedTokens > 0 {
                                    Text("·")
                                        .font(.system(size: 11))
                                        .foregroundStyle(AppTheme.textMuted(for: theme))
                                    Text(t("home.agent_bar.router_saved", Self.formattedNumber(routerSummary.savedTokens)))
                                        .font(.system(size: 11, weight: .medium))
                                        .monospacedDigit()
                                        .foregroundStyle(AppTheme.statusSuccess(for: theme))
                                } else if let tokens = summary.estimatedTokenCount, !summary.incompleteTokenEstimate {
                                    Text("·")
                                        .font(.system(size: 11))
                                        .foregroundStyle(AppTheme.textMuted(for: theme))
                                    Text(t("home.agent_bar.tokens", Self.formattedNumber(tokens)))
                                        .font(.system(size: 11, weight: .medium))
                                        .monospacedDigit()
                                        .foregroundStyle(AppTheme.textMuted(for: theme))
                                }
                            }
                        }
                    } else if isLoading {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.mini)
                            Text(t("home.agent_bar.loading"))
                                .font(.system(size: 11, weight: .regular))
                                .foregroundStyle(AppTheme.textMuted(for: theme))
                        }
                    } else {
                        Text(t("home.agent_bar.empty"))
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                    }
                }

                Spacer(minLength: 8)

                if let summary, !summary.skills.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            isSkillsExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(t(isSkillsExpanded ? "home.agent_bar.hide_skills" : "home.agent_bar.show_skills"))
                                .font(.system(size: 11, weight: .medium))
                            Image(systemName: isSkillsExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(AppTheme.toolbarButtonBackground(for: theme))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .overlay {
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                        }
                    }
                    .buttonStyle(.plain)
                }

                if effectiveGroupCount == 0 && canImportConfiguration {
                    Button(action: onImportConfiguration) {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.down.doc")
                                .font(.system(size: 10, weight: .semibold))
                            Text(t("home.agent_bar.import_action"))
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(AppTheme.pageBackground(for: theme))
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(AppTheme.brand(for: accent, in: theme))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                } else if effectiveGroupCount > 0 && canExportConfiguration {
                    Button(action: onExportConfiguration) {
                        HStack(spacing: 5) {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 10, weight: .semibold))
                            Text(t("home.agent_bar.copy_action"))
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.22 : 0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .overlay {
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(AppTheme.brand(for: accent, in: theme).opacity(0.32), lineWidth: 0.5)
                        }
                    }
                    .buttonStyle(.plain)
                }

                Button(action: onClearFilter) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(t("home.agent_bar.clear_filter"))
                .accessibilityLabel(t("home.agent_bar.clear_filter"))
            }

            if isSkillsExpanded, let summary, !summary.skills.isEmpty {
                Divider()
                    .overlay(AppTheme.cardBorder(for: theme))

                ScrollView(.vertical, showsIndicators: false) {
                    WrappingHStack(horizontalSpacing: 6, verticalSpacing: 6) {
                        ForEach(summary.skills) { item in
                            HStack(spacing: 4) {
                                Text(item.skillTitle)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                                if let tokens = item.estimatedTokens {
                                    Text("\(tokens)t")
                                        .font(.system(size: 10, weight: .regular, design: .monospaced))
                                        .foregroundStyle(AppTheme.textMuted(for: theme))
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(AppTheme.pageBackground(for: theme))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay {
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                            }
                            .help("\(item.groupTitle) / \(item.skillTitle)")
                        }
                    }
                }
                .frame(maxHeight: 116)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(AppTheme.surface(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private var agentIconTile: some View {
        let shape = RoundedRectangle(cornerRadius: 7)
        let foreground = AppTheme.textPrimary(for: theme)
        return ZStack {
            shape.fill(AppTheme.pageBackground(for: theme))
            if let asset = AgentIconLibrary.renderAsset(
                for: agentId,
                foreground: NSColor(foreground),
                cropToVisibleBounds: true
            ) {
                Image(nsImage: asset.image)
                    .renderingMode(asset.usesTemplateRendering ? .template : .original)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .foregroundStyle(foreground)
                    .padding(5)
            } else {
                Text(String(agentLabel.prefix(2)).uppercased())
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(foreground)
            }
        }
        .frame(width: 28, height: 28)
        .clipShape(shape)
        .overlay {
            shape.stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private func t(_ key: String, _ arguments: CVarArg...) -> String {
        L10n.string(key, locale: locale, arguments: arguments)
    }

    private static func formattedNumber(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}

struct CopyAgentConfigDialog: View {
    let mode: AgentCopyDialogMode
    let candidateAgentIds: [String]
    let labelForAgent: (String) -> String
    let previewProvider: (String, String, Bool) -> MainViewModel.AgentCopyPreview
    let isBusy: Bool
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let locale: Locale
    let onCancel: () -> Void
    let onConfirm: (String, String, String) -> Void

    @State private var selectedOtherAgentId: String
    @State private var disableExtraTargetGroups = false

    init(
        mode: AgentCopyDialogMode,
        candidateAgentIds: [String],
        labelForAgent: @escaping (String) -> String,
        previewProvider: @escaping (String, String, Bool) -> MainViewModel.AgentCopyPreview,
        isBusy: Bool,
        theme: DesktopThemeMode,
        accent: DesktopAccentColor,
        locale: Locale,
        onCancel: @escaping () -> Void,
        onConfirm: @escaping (String, String, String) -> Void
    ) {
        self.mode = mode
        self.candidateAgentIds = candidateAgentIds
        self.labelForAgent = labelForAgent
        self.previewProvider = previewProvider
        self.isBusy = isBusy
        self.theme = theme
        self.accent = accent
        self.locale = locale
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        _selectedOtherAgentId = State(initialValue: candidateAgentIds.first ?? "")
    }

    private var sourceAgentId: String {
        switch mode {
        case .exportFromSelected(let agentId):
            return agentId
        case .importIntoSelected:
            return selectedOtherAgentId
        }
    }

    private var targetAgentId: String {
        switch mode {
        case .exportFromSelected:
            return selectedOtherAgentId
        case .importIntoSelected(let agentId):
            return agentId
        }
    }

    private var isExportMode: Bool {
        if case .exportFromSelected = mode { return true }
        return false
    }

    private var preview: MainViewModel.AgentCopyPreview? {
        guard !sourceAgentId.isEmpty, !targetAgentId.isEmpty, sourceAgentId != targetAgentId else {
            return nil
        }
        return previewProvider(sourceAgentId, targetAgentId, disableExtraTargetGroups)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(t(isExportMode ? "home.agent_bar.copy_dialog.title" : "home.agent_bar.copy_dialog.import_title"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                Text(
                    isExportMode
                        ? t("home.agent_bar.copy_dialog.subtitle", labelForAgent(mode.anchorAgentId))
                        : t("home.agent_bar.copy_dialog.import_subtitle", labelForAgent(mode.anchorAgentId))
                )
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(AppTheme.textMuted(for: theme))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(t(isExportMode ? "home.agent_bar.copy_dialog.target_label" : "home.agent_bar.copy_dialog.source_label"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppTheme.textMuted(for: theme))

                WrappingHStack(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(candidateAgentIds, id: \.self) { agentId in
                        let isSelected = selectedOtherAgentId == agentId
                        Button {
                            selectedOtherAgentId = agentId
                        } label: {
                            Text(labelForAgent(agentId))
                                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(
                                    isSelected
                                        ? AppTheme.brand(for: accent, in: theme)
                                        : AppTheme.textPrimary(for: theme)
                                )
                                .padding(.horizontal, 10)
                                .frame(height: 28)
                                .background(
                                    isSelected
                                        ? AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.24 : 0.14)
                                        : AppTheme.pageBackground(for: theme)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 7)
                                        .stroke(
                                            isSelected
                                                ? AppTheme.brand(for: accent, in: theme).opacity(0.45)
                                                : AppTheme.cardBorder(for: theme),
                                            lineWidth: isSelected ? 1 : 0.5
                                        )
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if let preview {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.right.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                    Text(previewText(for: preview))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.pageBackground(for: theme))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                }
            }

            Button {
                disableExtraTargetGroups.toggle()
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: disableExtraTargetGroups ? "checkmark.square.fill" : "square")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(
                            disableExtraTargetGroups
                                ? AppTheme.brand(for: accent, in: theme)
                                : AppTheme.textMuted(for: theme)
                        )
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("home.agent_bar.copy_dialog.replace_checkbox", labelForAgent(targetAgentId)))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(AppTheme.textPrimary(for: theme))
                        Text(
                            disableExtraTargetGroups
                                ? t("home.agent_bar.copy_dialog.policy.replace_hint")
                                : t("home.agent_bar.copy_dialog.policy.merge_hint")
                        )
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                Spacer(minLength: 0)

                Button(t("settings.action.cancel"), action: onCancel)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(AppTheme.toolbarButtonBackground(for: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                Button {
                    let policy = disableExtraTargetGroups ? "replace-target-agent" : "only-fill-empty"
                    onConfirm(sourceAgentId, targetAgentId, policy)
                } label: {
                    HStack(spacing: 6) {
                        if isBusy {
                            ProgressView()
                                .controlSize(.mini)
                        }
                        Text(t("home.agent_bar.copy_dialog.confirm"))
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.pageBackground(for: theme))
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(AppTheme.brand(for: accent, in: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(selectedOtherAgentId.isEmpty || isBusy || (preview?.addedGroupCount == 0 && preview?.disabledGroupCount == 0))
                .opacity(selectedOtherAgentId.isEmpty || isBusy || (preview?.addedGroupCount == 0 && preview?.disabledGroupCount == 0) ? 0.55 : 1)
            }
        }
        .padding(18)
        .background(AppTheme.surface(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private func previewText(for preview: MainViewModel.AgentCopyPreview) -> String {
        let targetName = labelForAgent(targetAgentId)
        if preview.addedGroupCount == 0 && preview.disabledGroupCount == 0 {
            return t("home.agent_bar.copy_dialog.preview.already_synced")
        }
        if preview.disabledGroupCount > 0 {
            return t(
                "home.agent_bar.copy_dialog.preview.replace",
                targetName,
                preview.addedGroupCount,
                preview.disabledGroupCount
            )
        }
        return t(
            "home.agent_bar.copy_dialog.preview.merge",
            targetName,
            preview.addedGroupCount,
            preview.keptGroupCount
        )
    }

    private func t(_ key: String, _ arguments: CVarArg...) -> String {
        L10n.string(key, locale: locale, arguments: arguments)
    }
}

struct HomeProjectContextBar: View {
    let projectTitle: String
    let projectPath: String?
    let summary: MainViewModel.ProjectScopeStatusSummary?
    let isSyncing: Bool
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let locale: Locale
    let onSync: () -> Void
    let onRefresh: () -> Void

    private var needsAttention: Bool {
        guard let summary else { return false }
        return summary.gitStatus == "unavailable"
            || summary.excludeStatus == "drifted"
            || (summary.gitKind != "none" && summary.issueCount > 0)
    }

    var body: some View {
        if needsAttention {
            attentionBar
        } else {
            quietHealthyStrip
        }
    }

    private var quietHealthyStrip: some View {
        HStack(alignment: .center, spacing: 8) {
            Circle()
                .fill(statusColor)
                .frame(width: 7, height: 7)

            Text(projectTitle)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
                .lineLimit(1)

            Text(statusBadgeTitle)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(statusColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(statusColor.opacity(theme == .dark ? 0.20 : 0.12))
                .clipShape(Capsule())
                .help(statusDescription)

            if let summary, summary.worktreeCount > 1 {
                Text(t("project_scope.bar.worktrees", summary.worktreeCount))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(AppTheme.pageBackground(for: theme))
                    .clipShape(Capsule())
                    .overlay {
                        Capsule().stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                    }
            }

            if let projectPath {
                Text(Self.abbreviateHomePath(projectPath))
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            Button(action: onRefresh) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(t("project_scope.bar.refresh_help"))
            .accessibilityLabel(t("project_scope.bar.refresh_help"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(AppTheme.surface(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private var attentionBar: some View {
        HStack(alignment: .center, spacing: 10) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(projectTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                        .lineLimit(1)

                    Text(statusBadgeTitle)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(statusColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(statusColor.opacity(theme == .dark ? 0.22 : 0.12))
                        .clipShape(Capsule())
                }

                Text(statusDescription)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            if summary?.gitStatus != "unavailable" {
                Button(action: onSync) {
                    HStack(spacing: 5) {
                        if isSyncing {
                            ProgressView()
                                .controlSize(.mini)
                        }
                        Text(t("project_scope.bar.sync_action"))
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(AppTheme.pageBackground(for: theme))
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(AppTheme.brand(for: accent, in: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .disabled(isSyncing)
            }

            Button(action: onRefresh) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .frame(width: 28, height: 28)
                    .background(AppTheme.toolbarButtonBackground(for: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                    }
            }
            .buttonStyle(.plain)
            .help(t("project_scope.bar.refresh_help"))
            .accessibilityLabel(t("project_scope.bar.refresh_help"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(AppTheme.surface(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(statusColor.opacity(0.35), lineWidth: 0.75)
        }
    }

    private var statusColor: Color {
        guard let summary else { return AppTheme.textMuted(for: theme) }
        if summary.gitStatus == "unavailable" {
            return AppTheme.statusError(for: theme)
        }
        if needsAttention {
            return AppTheme.statusWarning(for: theme)
        }
        if summary.excludeStatus == "synced" {
            return AppTheme.statusSuccess(for: theme)
        }
        return AppTheme.textMuted(for: theme)
    }

    private var statusBadgeTitle: String {
        guard let summary else { return t("project_scope.bar.badge.checking") }
        if summary.gitStatus == "unavailable" {
            return t("project_scope.bar.badge.unavailable")
        }
        if summary.gitKind == "none" || summary.excludeStatus == "not-applicable" {
            return t("project_scope.bar.badge.non_git")
        }
        if needsAttention {
            return t("project_scope.bar.badge.needs_sync")
        }
        return t("project_scope.bar.badge.isolated")
    }

    private var statusDescription: String {
        guard let summary else {
            return projectPath ?? t("project_scope.bar.desc.checking")
        }
        if summary.gitStatus == "unavailable" {
            return t("project_scope.bar.desc.unavailable")
        }
        if summary.gitKind == "none" || summary.excludeStatus == "not-applicable" {
            return t("project_scope.bar.desc.non_git")
        }
        if needsAttention {
            return t("project_scope.bar.desc.needs_sync")
        }
        return t("project_scope.bar.desc.isolated")
    }

    private func t(_ key: String, _ arguments: CVarArg...) -> String {
        L10n.string(key, locale: locale, arguments: arguments)
    }

    private static func abbreviateHomePath(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }
}
