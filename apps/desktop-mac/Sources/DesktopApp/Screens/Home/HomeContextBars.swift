import AppKit
import SwiftUI

struct HomeAgentContextBar: View {
    let agentId: String
    let agentLabel: String
    let summary: MainViewModel.AgentEffectiveSummary?
    let isLoading: Bool
    let canCopyConfiguration: Bool
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let locale: Locale
    let onCopyConfiguration: () -> Void
    let onClearFilter: () -> Void

    @State private var isSkillsExpanded = false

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

                        Text(t("home.agent_bar.scope_badge"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.22 : 0.12))
                            .clipShape(Capsule())
                    }

                    if let summary {
                        HStack(spacing: 6) {
                            Text(t("home.agent_bar.counts", summary.groupCount, summary.skillCount))
                                .font(.system(size: 11, weight: .regular))
                                .foregroundStyle(AppTheme.textMuted(for: theme))

                            if let tokens = summary.estimatedTokenCount, !summary.incompleteTokenEstimate {
                                Text("·")
                                    .font(.system(size: 11, weight: .regular))
                                    .foregroundStyle(AppTheme.textMuted(for: theme))
                                Text(t("home.agent_bar.tokens", Self.formattedNumber(tokens)))
                                    .font(.system(size: 11, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(AppTheme.textMuted(for: theme))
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

                if canCopyConfiguration {
                    Button(action: onCopyConfiguration) {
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
    let sourceAgentId: String
    let sourceAgentLabel: String
    let targetAgentIds: [String]
    let labelForAgent: (String) -> String
    let isBusy: Bool
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let locale: Locale
    let onCancel: () -> Void
    let onConfirm: (String, String) -> Void

    @State private var selectedTargetId: String
    @State private var conflictPolicy: String = "only-fill-empty"

    init(
        sourceAgentId: String,
        sourceAgentLabel: String,
        targetAgentIds: [String],
        labelForAgent: @escaping (String) -> String,
        isBusy: Bool,
        theme: DesktopThemeMode,
        accent: DesktopAccentColor,
        locale: Locale,
        onCancel: @escaping () -> Void,
        onConfirm: @escaping (String, String) -> Void
    ) {
        self.sourceAgentId = sourceAgentId
        self.sourceAgentLabel = sourceAgentLabel
        self.targetAgentIds = targetAgentIds
        self.labelForAgent = labelForAgent
        self.isBusy = isBusy
        self.theme = theme
        self.accent = accent
        self.locale = locale
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        _selectedTargetId = State(initialValue: targetAgentIds.first ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(t("home.agent_bar.copy_dialog.title"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                Text(t("home.agent_bar.copy_dialog.subtitle", sourceAgentLabel))
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(t("home.agent_bar.copy_dialog.target_label"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppTheme.textMuted(for: theme))

                WrappingHStack(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(targetAgentIds, id: \.self) { targetId in
                        let isSelected = selectedTargetId == targetId
                        Button {
                            selectedTargetId = targetId
                        } label: {
                            Text(labelForAgent(targetId))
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

            VStack(alignment: .leading, spacing: 6) {
                Text(t("home.agent_bar.copy_dialog.policy_label"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppTheme.textMuted(for: theme))

                Picker("", selection: $conflictPolicy) {
                    Text(t("home.agent_bar.copy_dialog.policy.merge")).tag("only-fill-empty")
                    Text(t("home.agent_bar.copy_dialog.policy.replace")).tag("overwrite")
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .environment(\.colorScheme, theme == .dark ? .dark : .light)

                Text(
                    conflictPolicy == "only-fill-empty"
                        ? t("home.agent_bar.copy_dialog.policy.merge_hint")
                        : t("home.agent_bar.copy_dialog.policy.replace_hint")
                )
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .fixedSize(horizontal: false, vertical: true)
            }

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
                    onConfirm(selectedTargetId, conflictPolicy)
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
                .disabled(selectedTargetId.isEmpty || isBusy)
                .opacity(selectedTargetId.isEmpty || isBusy ? 0.55 : 1)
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

    var body: some View {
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
                }

                Text(statusDescription)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 8)

            if needsSyncAction {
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
                    .contentShape(RoundedRectangle(cornerRadius: 7))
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
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private var needsSyncAction: Bool {
        guard let summary else { return false }
        return summary.excludeStatus == "drifted" || (summary.gitStatus != "unavailable" && summary.gitKind != "none" && summary.issueCount > 0)
    }

    private var statusColor: Color {
        guard let summary else { return AppTheme.textMuted(for: theme) }
        if summary.gitStatus == "unavailable" {
            return AppTheme.statusError(for: theme)
        }
        if needsSyncAction {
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
        if needsSyncAction {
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
        if needsSyncAction {
            return t("project_scope.bar.desc.needs_sync")
        }
        return t("project_scope.bar.desc.isolated")
    }

    private func t(_ key: String, _ arguments: CVarArg...) -> String {
        L10n.string(key, locale: locale, arguments: arguments)
    }
}
