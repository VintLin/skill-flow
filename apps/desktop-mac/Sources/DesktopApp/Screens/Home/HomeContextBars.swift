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

struct ProjectEditorDraft: Equatable {
    enum ValidationError: Error, Equatable {
        case pathRequired
        case disallowedPath
        case pathMissing

        var localizationKey: String {
            switch self {
            case .pathRequired:
                return "project_scope.editor.error.path_required"
            case .disallowedPath:
                return "project_scope.editor.error.disallowed_path"
            case .pathMissing:
                return "project_scope.editor.error.path_missing"
            }
        }
    }

    let projectId: String?
    var title: String
    var projectPath: String

    func validated(
        homeDirectory: String = NSHomeDirectory(),
        fileManager: FileManager = .default
    ) -> Result<ProjectEditorDraft, ValidationError> {
        let trimmed = projectPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure(.pathRequired)
        }
        let standardized = URL(fileURLWithPath: trimmed).standardizedFileURL.path
        let home = URL(fileURLWithPath: homeDirectory).standardizedFileURL.path
        if standardized == "/" || standardized == home {
            return .failure(.disallowedPath)
        }
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: standardized, isDirectory: &isDir), isDir.boolValue else {
            return .failure(.pathMissing)
        }
        return .success(
            ProjectEditorDraft(
                projectId: projectId,
                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                projectPath: standardized
            )
        )
    }
}

struct HomeTagAgentToggleItem: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let state: TargetSelectionTriState
    let enabledGroupCount: Int
    let totalGroupCount: Int

    var nextEnabledOnTap: Bool {
        state != .all
    }
}

enum HomeTagAgentBatchResolver {
    nonisolated static func actionableSourceIds(
        from visibleCards: [GroupCardModel],
        taggedSourceIdSet: Set<String>,
        isActionableSource: (String) -> Bool
    ) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for card in visibleCards {
            guard !card.isVirtualGroup, !card.isLegacyFrozenCollection else { continue }
            let candidateIds = card.isAuthorGroup ? card.memberSourceIds : [card.id]
            for sourceId in candidateIds {
                guard taggedSourceIdSet.contains(sourceId),
                      isActionableSource(sourceId),
                      seen.insert(sourceId).inserted else {
                    continue
                }
                result.append(sourceId)
            }
        }
        return result
    }

    nonisolated static func toggleItems(
        targetIds: [String],
        sourceIds: [String],
        labelForTarget: (String) -> String,
        triStateForSourceTarget: (String, String) -> TargetSelectionTriState
    ) -> [HomeTagAgentToggleItem] {
        guard !sourceIds.isEmpty else { return [] }
        return targetIds.map { targetId in
            var allCount = 0
            var anyEnabledCount = 0
            for sourceId in sourceIds {
                let state = triStateForSourceTarget(sourceId, targetId)
                if state == .all {
                    allCount += 1
                    anyEnabledCount += 1
                } else if state == .partial {
                    anyEnabledCount += 1
                }
            }
            let aggregateState: TargetSelectionTriState
            if allCount == sourceIds.count {
                aggregateState = .all
            } else if anyEnabledCount == 0 {
                aggregateState = .none
            } else {
                aggregateState = .partial
            }
            return HomeTagAgentToggleItem(
                id: targetId,
                label: labelForTarget(targetId),
                state: aggregateState,
                enabledGroupCount: anyEnabledCount,
                totalGroupCount: sourceIds.count
            )
        }
    }
}

struct HomeTagContextBar: View {
    let tag: GroupTagDisplayItem
    let actionableGroupCount: Int
    let targets: [HomeTagAgentToggleItem]
    let togglingTargetId: String?
    let isDisabled: Bool
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let locale: Locale
    let onToggleTarget: (HomeTagAgentToggleItem) -> Void
    let onClearFilter: () -> Void

    private func t(_ key: String, _ arguments: CVarArg...) -> String {
        L10n.string(key, locale: locale, arguments: arguments)
    }

    var body: some View {
        let tagTint = AppTheme.brand(for: tag.accent, in: theme)

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 4) {
                    Text("#")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(tagTint)
                    Text(tag.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(tagTint.opacity(theme == .dark ? 0.18 : 0.11))
                .clipShape(Capsule())
                .overlay {
                    Capsule()
                        .stroke(tagTint.opacity(theme == .dark ? 0.34 : 0.24), lineWidth: 0.6)
                }

                Text(t("home.tag_bar.group_count", actionableGroupCount))
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))

                Spacer(minLength: 8)

                Button(action: onClearFilter) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(t("home.tag_bar.clear_filter"))
                .accessibilityLabel(t("home.tag_bar.clear_filter"))
            }

            if !targets.isEmpty {
                WrappingHStack(horizontalSpacing: 7, verticalSpacing: 7) {
                    ForEach(targets) { item in
                        tagAgentTogglePill(item)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(AppTheme.surface(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private func tagAgentTogglePill(_ item: HomeTagAgentToggleItem) -> some View {
        let isRunning = togglingTargetId == item.id
        let isEnabled = item.state != .none
        let isAll = item.state == .all
        let brand = AppTheme.brand(for: accent, in: theme)
        let foreground = isEnabled
            ? AppTheme.textPrimary(for: theme)
            : AppTheme.textMuted(for: theme)
        let fillColor: Color = {
            if isAll {
                return brand.opacity(theme == .dark ? 0.18 : 0.10)
            }
            if item.state == .partial {
                return brand.opacity(theme == .dark ? 0.10 : 0.05)
            }
            return AppTheme.pageBackground(for: theme)
        }()
        let borderColor: Color = {
            if isAll {
                return brand.opacity(theme == .dark ? 0.45 : 0.35)
            }
            if item.state == .partial {
                return brand.opacity(theme == .dark ? 0.30 : 0.24)
            }
            return AppTheme.cardBorder(for: theme)
        }()
        let helpText = item.nextEnabledOnTap
            ? t("home.tag_bar.agent_enable_help", tag.title, item.totalGroupCount, item.label)
            : t("home.tag_bar.agent_disable_help", tag.title, item.totalGroupCount, item.label)

        return Button {
            onToggleTarget(item)
        } label: {
            HStack(spacing: 6) {
                if let asset = AgentIconLibrary.renderAsset(
                    for: item.id,
                    foreground: NSColor(foreground),
                    isEnabled: isEnabled,
                    theme: theme,
                    cropToVisibleBounds: true
                ) {
                    Image(nsImage: asset.image)
                        .renderingMode(asset.usesTemplateRendering ? .template : .original)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .foregroundStyle(foreground)
                        .frame(width: 14, height: 14)
                        .opacity(isEnabled ? 1.0 : 0.52)
                } else {
                    Text(String(item.label.prefix(2)).uppercased())
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(foreground)
                        .frame(width: 14, height: 14)
                }

                Text(item.label)
                    .font(.system(size: 12, weight: isEnabled ? .medium : .regular))
                    .foregroundStyle(foreground)
                    .lineLimit(1)

                if isRunning {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.72)
                } else if item.state == .partial {
                    Text("\(item.enabledGroupCount)/\(item.totalGroupCount)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(brand)
                } else if isAll {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(brand)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(fillColor)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .stroke(borderColor, lineWidth: isAll ? 0.8 : 0.5)
            }
        }
        .buttonStyle(.plain)
        .disabled(isDisabled || togglingTargetId != nil)
        .help(helpText)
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
                .scrollIndicators(.never)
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
        AgentTileIconView(
            agentId: agentId,
            label: agentLabel,
            size: 28,
            iconPadding: 5,
            cornerRadius: 7,
            isSelected: false,
            theme: theme,
            accent: accent
        )
    }

    private func t(_ key: String, _ arguments: CVarArg...) -> String {
        L10n.string(key, locale: locale, arguments: arguments)
    }

    private static let decimalNumberFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter
    }()

    private static func formattedNumber(_ value: Int) -> String {
        decimalNumberFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}

struct AgentTileIconView: View {
    let agentId: String
    let label: String
    let size: CGFloat
    let iconPadding: CGFloat
    let cornerRadius: CGFloat
    let isSelected: Bool
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        let foreground = isSelected
            ? AppTheme.textPrimary(for: theme)
            : AppTheme.textPrimary(for: theme).opacity(0.84)

        return ZStack {
            if isSelected {
                shape.fill(AppTheme.surface(for: theme))
            }
            if let asset = AgentIconLibrary.renderAsset(
                for: agentId,
                foreground: NSColor(foreground),
                isEnabled: true,
                theme: theme,
                cropToVisibleBounds: true
            ) {
                Image(nsImage: asset.image)
                    .renderingMode(asset.usesTemplateRendering ? .template : .original)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .foregroundStyle(foreground)
                    .padding(max(2, iconPadding - 1))
            } else {
                Text(String(label.prefix(2)).uppercased())
                    .font(.system(size: max(9, size * 0.28), weight: .bold, design: .monospaced))
                    .foregroundStyle(foreground)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay {
            if isSelected {
                shape.stroke(AppTheme.cardStroke(for: theme), lineWidth: 0.8)
            }
        }
    }
}

struct CopyAgentConfigDialog: View {
    let mode: AgentCopyDialogMode
    let candidateAgentIds: [String]
    let labelForAgent: (String) -> String
    let previewProvider: (String, [String], Bool) -> MainViewModel.AgentCopyPreview
    let isBusy: Bool
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let locale: Locale
    let onCancel: () -> Void
    let onConfirm: (String, [String], String) -> Void

    @State private var selectedOtherAgentIds: Set<String>
    @State private var disableExtraTargetGroups = false

    init(
        mode: AgentCopyDialogMode,
        candidateAgentIds: [String],
        labelForAgent: @escaping (String) -> String,
        previewProvider: @escaping (String, [String], Bool) -> MainViewModel.AgentCopyPreview,
        isBusy: Bool,
        theme: DesktopThemeMode,
        accent: DesktopAccentColor,
        locale: Locale,
        onCancel: @escaping () -> Void,
        onConfirm: @escaping (String, [String], String) -> Void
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
        if case .importIntoSelected = mode, let first = candidateAgentIds.first {
            _selectedOtherAgentIds = State(initialValue: [first])
        } else if candidateAgentIds.count == 1, let first = candidateAgentIds.first {
            _selectedOtherAgentIds = State(initialValue: [first])
        } else {
            _selectedOtherAgentIds = State(initialValue: [])
        }
    }

    private var isExportMode: Bool {
        if case .exportFromSelected = mode { return true }
        return false
    }

    private var orderedSelectedOtherIds: [String] {
        candidateAgentIds.filter { selectedOtherAgentIds.contains($0) }
    }

    private var sourceAgentId: String {
        switch mode {
        case .exportFromSelected(let agentId):
            return agentId
        case .importIntoSelected:
            return orderedSelectedOtherIds.first ?? ""
        }
    }

    private var targetAgentIds: [String] {
        switch mode {
        case .exportFromSelected:
            return orderedSelectedOtherIds
        case .importIntoSelected(let agentId):
            return [agentId]
        }
    }

    private var preview: MainViewModel.AgentCopyPreview? {
        guard !sourceAgentId.isEmpty, !targetAgentIds.isEmpty else {
            return nil
        }
        return previewProvider(sourceAgentId, targetAgentIds, disableExtraTargetGroups)
    }

    private var allTargetsSelected: Bool {
        !candidateAgentIds.isEmpty && selectedOtherAgentIds.count == candidateAgentIds.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 8) {
                AgentTileIconView(
                    agentId: mode.anchorAgentId,
                    label: labelForAgent(mode.anchorAgentId),
                    size: 24,
                    iconPadding: 4,
                    cornerRadius: 6,
                    isSelected: true,
                    theme: theme,
                    accent: accent
                )
                Text(
                    isExportMode
                        ? t("home.agent_bar.copy_dialog.title_compact", labelForAgent(mode.anchorAgentId))
                        : t("home.agent_bar.copy_dialog.import_title_compact", labelForAgent(mode.anchorAgentId))
                )
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
                .lineLimit(1)
                .truncationMode(.tail)
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 6) {
                    Text(t(isExportMode ? "home.agent_bar.copy_dialog.target_label" : "home.agent_bar.copy_dialog.source_label"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                    if isExportMode && !orderedSelectedOtherIds.isEmpty {
                        Text(t("home.agent_bar.copy_dialog.selected_count", orderedSelectedOtherIds.count))
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.22 : 0.12))
                            .clipShape(Capsule())
                    }
                    Spacer(minLength: 0)
                    if isExportMode && candidateAgentIds.count > 1 {
                        Button(t(allTargetsSelected ? "home.agent_bar.copy_dialog.clear_all" : "home.agent_bar.copy_dialog.select_all")) {
                            if allTargetsSelected {
                                selectedOtherAgentIds.removeAll()
                            } else {
                                selectedOtherAgentIds = Set(candidateAgentIds)
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                    }
                }

                WrappingHStack(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(candidateAgentIds, id: \.self) { agentId in
                        let isSelected = selectedOtherAgentIds.contains(agentId)
                        let label = labelForAgent(agentId)
                        Button {
                            if isExportMode {
                                if isSelected {
                                    selectedOtherAgentIds.remove(agentId)
                                } else {
                                    selectedOtherAgentIds.insert(agentId)
                                }
                            } else {
                                selectedOtherAgentIds = [agentId]
                            }
                        } label: {
                            VStack(spacing: 4) {
                                AgentTileIconView(
                                    agentId: agentId,
                                    label: label,
                                    size: 36,
                                    iconPadding: 7,
                                    cornerRadius: 9,
                                    isSelected: isSelected,
                                    theme: theme,
                                    accent: accent
                                )
                                .overlay(alignment: .topTrailing) {
                                    if isSelected {
                                        Circle()
                                            .fill(AppTheme.brand(for: accent, in: theme))
                                            .frame(width: 12, height: 12)
                                            .overlay {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 7, weight: .bold))
                                                    .foregroundStyle(AppTheme.pageBackground(for: theme))
                                            }
                                            .offset(x: 3, y: -3)
                                    }
                                }
                                Text(label)
                                    .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(
                                        isSelected
                                            ? AppTheme.textPrimary(for: theme)
                                            : AppTheme.textMuted(for: theme)
                                    )
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            .frame(width: 56)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(label)
                        .accessibilityLabel(label)
                    }
                }
            }

            impactPreviewStrip

            HStack(alignment: .center, spacing: 12) {
                Text(t("home.agent_bar.copy_dialog.mode_label"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))

                Spacer(minLength: 0)

                SkillFlowSegmentedControl(
                    selection: $disableExtraTargetGroups,
                    options: [
                        .init(value: false, title: t("home.agent_bar.copy_dialog.mode.merge")),
                        .init(value: true, title: t("home.agent_bar.copy_dialog.mode.replace")),
                    ],
                    theme: theme,
                    accent: accent,
                    size: .regular
                )
                .frame(width: 172)
                .help(
                    disableExtraTargetGroups
                        ? t("home.agent_bar.copy_dialog.policy.replace_hint")
                        : t("home.agent_bar.copy_dialog.policy.merge_hint")
                )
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
                    let policy = disableExtraTargetGroups ? "replace-target-agent" : "only-fill-empty"
                    onConfirm(sourceAgentId, targetAgentIds, policy)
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
                .disabled(isConfirmDisabled)
                .opacity(isConfirmDisabled ? 0.55 : 1)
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

    @ViewBuilder
    private var impactPreviewStrip: some View {
        HStack(spacing: 14) {
            if let preview {
                if preview.addedGroupCount == 0 && preview.disabledGroupCount == 0 {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(AppTheme.statusSuccess(for: theme))
                        Text(t("home.agent_bar.copy_dialog.already_synced_short"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                    }
                } else {
                    if preview.addedGroupCount > 0 {
                        previewMetric(
                            value: "+\(preview.addedGroupCount)",
                            label: t("home.agent_bar.copy_dialog.metric.add"),
                            color: AppTheme.brand(for: accent, in: theme)
                        )
                    }
                    if preview.disabledGroupCount > 0 {
                        previewMetric(
                            value: "-\(preview.disabledGroupCount)",
                            label: t("home.agent_bar.copy_dialog.metric.disable"),
                            color: AppTheme.statusWarning(for: theme)
                        )
                    } else if preview.keptGroupCount > 0 {
                        previewMetric(
                            value: "\(preview.keptGroupCount)",
                            label: t("home.agent_bar.copy_dialog.metric.keep"),
                            color: AppTheme.textMuted(for: theme)
                        )
                    }
                }
            } else {
                Text(t("home.agent_bar.copy_dialog.pick_hint"))
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.pageBackground(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private func previewMetric(value: String, label: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Text(value)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(color)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(AppTheme.textMuted(for: theme))
        }
    }

    private var isConfirmDisabled: Bool {
        orderedSelectedOtherIds.isEmpty
            || isBusy
            || (preview?.addedGroupCount == 0 && preview?.disabledGroupCount == 0)
    }

    private func t(_ key: String, _ arguments: CVarArg...) -> String {
        L10n.string(key, locale: locale, arguments: arguments)
    }
}

struct ProjectEditorDialog: View {
    @Binding var draft: ProjectEditorDraft
    let isBusy: Bool
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let locale: Locale
    let onCancel: () -> Void
    let onSave: () -> Void

    @State private var validationMessage: String?

    private var isEditing: Bool {
        draft.projectId != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(t(isEditing ? "project_scope.editor.edit_title" : "project_scope.editor.add_title"))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary(for: theme))

            VStack(alignment: .leading, spacing: 6) {
                Text(t("project_scope.editor.path_label"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppTheme.textMuted(for: theme))

                HStack(spacing: 8) {
                    TextField(t("project_scope.editor.path_placeholder"), text: $draft.projectPath)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(AppTheme.headerControlFill(for: theme))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                        }
                        .onChange(of: draft.projectPath) { _, _ in
                            validationMessage = nil
                        }

                    Button(t("project_scope.editor.choose_folder")) {
                        chooseFolder()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(AppTheme.toolbarButtonBackground(for: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(t("project_scope.editor.name_label"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppTheme.textMuted(for: theme))

                TextField(t("project_scope.editor.name_placeholder"), text: $draft.title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(AppTheme.headerControlFill(for: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                    }
                    .onSubmit {
                        validateAndSave()
                    }
            }

            if let validationMessage {
                Text(validationMessage)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppTheme.statusError(for: theme))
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
                    validateAndSave()
                } label: {
                    HStack(spacing: 6) {
                        if isBusy {
                            ProgressView()
                                .controlSize(.mini)
                        }
                        Text(t(isEditing ? "rename.dialog.save" : "project_scope.editor.add_confirm"))
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.pageBackground(for: theme))
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(AppTheme.brand(for: accent, in: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(draft.projectPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isBusy)
                .opacity(draft.projectPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isBusy ? 0.55 : 1)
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

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        if !draft.projectPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            panel.directoryURL = URL(fileURLWithPath: draft.projectPath)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        draft.projectPath = url.path
        validationMessage = nil
    }

    private func validateAndSave() {
        switch draft.validated() {
        case .success(let validatedDraft):
            draft = validatedDraft
            validationMessage = nil
            onSave()
        case .failure(let error):
            validationMessage = t(error.localizationKey)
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

    private var isNonGit: Bool {
        guard let summary else { return false }
        return summary.gitKind == "none" && summary.excludeStatus == "not-applicable"
    }

    private var isDirectoryUnavailable: Bool {
        guard let summary else { return false }
        return !isNonGit && (summary.excludeStatus == "unavailable" || summary.gitStatus == "unreadable")
    }

    private var needsAttention: Bool {
        guard let summary else { return false }
        if isDirectoryUnavailable { return true }
        if isNonGit { return false }
        return summary.excludeStatus == "drifted" || summary.issueCount > 0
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

            if !isDirectoryUnavailable {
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
        if isDirectoryUnavailable {
            return AppTheme.statusError(for: theme)
        }
        if isNonGit {
            return AppTheme.textMuted(for: theme)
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
        guard summary != nil else { return t("project_scope.bar.badge.checking") }
        if isDirectoryUnavailable {
            return t("project_scope.bar.badge.unavailable")
        }
        if isNonGit {
            return t("project_scope.bar.badge.non_git")
        }
        if needsAttention {
            return t("project_scope.bar.badge.needs_sync")
        }
        return t("project_scope.bar.badge.isolated")
    }

    private var statusDescription: String {
        guard summary != nil else {
            return projectPath ?? t("project_scope.bar.desc.checking")
        }
        if isDirectoryUnavailable {
            return t("project_scope.bar.desc.unavailable")
        }
        if isNonGit {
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
