import SwiftUI

struct ImportScreen: View {
    @Environment(\.locale) private var locale

    let container: ImportScreenContainer
    @Bindable var screenState: ImportScreenState
    let gridColumnCount: Int
    let gridFrameWidth: CGFloat
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let onChooseLocalDirectory: (() -> Void)?

    init(
        container: ImportScreenContainer,
        screenState: ImportScreenState,
        gridColumnCount: Int,
        gridFrameWidth: CGFloat,
        theme: DesktopThemeMode,
        accent: DesktopAccentColor,
        onChooseLocalDirectory: (() -> Void)? = nil
    ) {
        self.container = container
        self.screenState = screenState
        self.gridColumnCount = gridColumnCount
        self.gridFrameWidth = gridFrameWidth
        self.theme = theme
        self.accent = accent
        self.onChooseLocalDirectory = onChooseLocalDirectory
    }

    var body: some View {
        let snapshot = container.snapshot(locale: locale)
        let displayedCards = snapshot?.content ?? []
        let submittedQuery = snapshot?.submittedQuery ?? ""
        let searchPhase = snapshot?.searchPhase ?? .idle
        let importPhases = snapshot?.importPhases ?? [:]
        let isLocalScanMode = submittedQuery.isEmpty && container.importPageMode == .localScan
        let unmatchedCandidates = isLocalScanMode ? container.unmatchedExternalCandidates(for: displayedCards) : []
        let totalVisibleItemCount = displayedCards.count + unmatchedCandidates.count

        return ZStack {
            Group {
                if !isLocalScanMode && Self.usesCenteredStandaloneState(searchPhase: searchPhase, cardCount: totalVisibleItemCount) {
                    centeredStateContent(
                        searchPhase: searchPhase,
                        submittedQuery: submittedQuery,
                        isLocalScanMode: false
                    )
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            if isLocalScanMode {
                                localDiscoveryHeaderBar(
                                    itemCount: totalVisibleItemCount,
                                    isScanning: {
                                        if case .loading = searchPhase { return true }
                                        return false
                                    }()
                                )
                            }

                            if isLocalScanMode && Self.usesCenteredStandaloneState(searchPhase: searchPhase, cardCount: totalVisibleItemCount) {
                                centeredStateContent(
                                    searchPhase: searchPhase,
                                    submittedQuery: submittedQuery,
                                    isLocalScanMode: true
                                )
                                .frame(maxWidth: .infinity, minHeight: 260, alignment: .center)
                            } else {
                                if !unmatchedCandidates.isEmpty {
                                    externalCandidatesSection(unmatchedCandidates)
                                }
                                if !displayedCards.isEmpty {
                                    contentBody(cards: displayedCards, importPhases: importPhases)
                                }
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let card = container.securityReviewCard {
                ZStack {
                    Color.black.opacity(theme == .dark ? 0.35 : 0.18)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            container.cancelSecurityReview()
                        }

                    securityReviewDialog(card)
                        .frame(maxWidth: 460)
                        .shadow(color: AppTheme.softShadow(for: theme), radius: 18, y: 8)
                }
                .transition(.opacity)
                .zIndex(60)
            }
        }
    }

    private func localDiscoveryHeaderBar(itemCount: Int, isScanning: Bool) -> some View {
        HStack {
            Spacer(minLength: 0)
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(t("import.mode.local_scan"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary(for: theme))
                        if itemCount > 0 {
                            Text("\(itemCount)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.22 : 0.12))
                                .clipShape(Capsule())
                        }
                    }
                    Text(t("import.local.discovery.subtitle"))
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                }

                Spacer(minLength: 8)

                if let onChooseLocalDirectory {
                    Button(action: onChooseLocalDirectory) {
                        HStack(spacing: 6) {
                            actionIcon(.importLocal, size: 12)
                                .foregroundStyle(AppTheme.textPrimary(for: theme))
                            Text(t("import.local.choose_folder"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary(for: theme))
                        }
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
                    .help(t("import.local.button.help"))
                }

                Button {
                    Task { await container.rescanLocalDiscovery() }
                } label: {
                    Group {
                        if isScanning {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(AppTheme.textMuted(for: theme))
                        }
                    }
                    .frame(width: 28, height: 28)
                    .background(AppTheme.toolbarButtonBackground(for: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isScanning)
                .help(t("import.local.rescan_help"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(AppTheme.surface(for: theme))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
            }
            .frame(maxWidth: gridFrameWidth, alignment: .leading)
            Spacer(minLength: 0)
        }
    }

    private func externalCandidatesSection(_ candidates: [SourceManagement.ExternalSkillCandidate]) -> some View {
        HStack {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(candidates) { candidate in
                    externalCandidateRow(candidate)
                }
            }
            .frame(maxWidth: gridFrameWidth, alignment: .leading)
            Spacer(minLength: 0)
        }
    }

    private func externalCandidateRow(_ candidate: SourceManagement.ExternalSkillCandidate) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(AppTheme.statusWarning(for: theme).opacity(theme == .dark ? 0.20 : 0.14))
                Image(systemName: "tray.and.arrow.down")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppTheme.statusWarning(for: theme))
            }
            .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(candidate.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                        .lineLimit(1)

                    Text(t("import.local.external.agent_count", candidate.observedTargets.count))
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

                if !candidate.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(candidate.description)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                let displayPath = Self.abbreviateHomePath(candidate.sharedRoots.first ?? candidate.path)
                Text(
                    candidate.sharedRoots.first != nil
                        ? t("home.external_takeover.shared_root", displayPath)
                        : displayPath
                )
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .lineLimit(1)
                .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Button {
                    Task { await container.migrateExternalCandidate(candidate) }
                } label: {
                    Text(t("home.external_takeover.take_over"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.pageBackground(for: theme))
                        .padding(.horizontal, 11)
                        .frame(height: 28)
                        .background(AppTheme.brand(for: accent, in: theme))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)

                Button {
                    Task { await container.observeExternalCandidate(candidate) }
                } label: {
                    Text(t("home.external_takeover.observe"))
                        .font(.system(size: 11, weight: .medium))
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

                Button {
                    container.ignoreExternalCandidate(candidate)
                } label: {
                    Text(t("home.external_takeover.ignore"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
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

    private func securityReviewDialog(_ card: ImportViewModel.Card) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppTheme.statusWarning(for: theme))
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("security.scan.title"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                    Text(card.title)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .lineLimit(1)
                }
            }

            if let scan = card.securityScan {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text(t("security.scan.warning_count", "\(scan.warningCount)"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AppTheme.statusWarning(for: theme))
                        if scan.coverage == "partial" {
                            Text("·")
                                .foregroundStyle(AppTheme.textMuted(for: theme))
                            Text(t("security.scan.partial"))
                                .font(.system(size: 11, weight: .regular))
                                .foregroundStyle(AppTheme.textMuted(for: theme))
                        }
                    }

                    if scan.findings.isEmpty {
                        Text(t("security.scan.review_hint"))
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(scan.findings.prefix(5)) { finding in
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(SecurityFindingKindLocalizer.localizedLabel(for: finding.kind, locale: locale))
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(AppTheme.statusWarning(for: theme))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(AppTheme.statusWarning(for: theme).opacity(theme == .dark ? 0.20 : 0.14))
                                                .clipShape(Capsule())
                                            Text("\(finding.file):\(finding.line)")
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundStyle(AppTheme.textMuted(for: theme))
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                        }
                                        if !finding.snippet.isEmpty {
                                            Text(finding.snippet)
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(AppTheme.textPrimary(for: theme))
                                                .lineLimit(2)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                if scan.warningCount > scan.findings.prefix(5).count {
                                    Text(t("security.scan.more_findings", scan.warningCount - scan.findings.prefix(5).count))
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(AppTheme.textMuted(for: theme))
                                }
                            }
                        }
                        .frame(maxHeight: 180)
                    }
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

            HStack(spacing: 8) {
                Spacer(minLength: 0)

                Button(t("security.scan.cancel")) {
                    container.cancelSecurityReview()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(AppTheme.toolbarButtonBackground(for: theme))
                .clipShape(RoundedRectangle(cornerRadius: 8))

                Button(t("security.scan.continue")) {
                    Task { await container.continueSecurityReview() }
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.pageBackground(for: theme))
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(AppTheme.brand(for: accent, in: theme))
                .clipShape(RoundedRectangle(cornerRadius: 8))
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
    private func centeredStateContent(
        searchPhase: ImportLoadPhase,
        submittedQuery: String,
        isLocalScanMode: Bool
    ) -> some View {
        if Self.loadingPresentationStyle(searchPhase: searchPhase, cardCount: 0) == .spinner {
            importLoadingIndicator
        } else if case .failed(let message) = searchPhase {
            emptyState(
                title: t("import.failed.title"),
                subtitle: message.resolve(locale: locale),
                chromed: Self.usesChromedEmptyState(searchPhase: searchPhase, cardCount: 0)
            )
        } else if isLocalScanMode {
            emptyState(
                title: t("import.empty.local_scan.title"),
                subtitle: t("import.empty.local_scan.subtitle"),
                chromed: Self.usesChromedEmptyState(searchPhase: searchPhase, cardCount: 0)
            )
        } else {
            emptyState(
                title: t("home.empty.title"),
                subtitle: submittedQuery.isEmpty
                    ? t("import.empty.recommended")
                    : t("import.empty.search"),
                chromed: Self.usesChromedEmptyState(searchPhase: searchPhase, cardCount: 0)
            )
        }
    }

    private var importLoadingIndicator: some View {
        VStack(spacing: 10) {
            ProgressView()
                .controlSize(.regular)
            Text(t("common.loading.groups"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 220)
    }

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.fixed(304), spacing: 14), count: gridColumnCount)
    }

    @ViewBuilder
    private func contentBody(
        cards: [ImportViewModel.Card],
        importPhases: [String: GroupOperationQueue.Phase]
    ) -> some View {
        HStack {
            Spacer(minLength: 0)
            LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(cards) { card in
                    importCard(card, phase: importPhases[card.id])
                        .task(id: Self.skillDetailsPrefetchTaskKey(for: card)) {
                            guard Self.needsSkillDetailsPrefetch(for: card) else {
                                return
                            }
                            await container.prefetchGroupSkillDetailsIfNeeded(card.id)
                        }
                }
            }
            .frame(maxWidth: gridFrameWidth, alignment: .center)
            Spacer(minLength: 0)
        }
    }

    private func importCard(
        _ card: ImportViewModel.Card,
        phase: GroupOperationQueue.Phase?
    ) -> some View {
        let isQueued = phase == .queued
        let isRunning = phase == .running

        return VStack(alignment: .leading, spacing: 8) {
            SharedGroupCard(
                card: importCardModel(for: card),
                theme: theme,
                accent: accent,
                displayMode: displayMode(for: card),
                clickPolicy: .importSearch,
                skillsCollapsed: false,
                isUpdating: isRunning,
                isQueued: isQueued,
                onOpen: nil,
                onUpdate: {},
                onTogglePinned: {},
                onDelete: {},
                onToggleSkill: { skillId, enabled in
                    container.setSkill(skillId, enabled: enabled, for: card)
                },
                onToggleAllSkills: {
                    container.toggleAllSkills(for: card)
                },
                onToggleTarget: { targetId, enabled, _ in
                    container.handleTargetToggle(targetId, enabled: enabled, for: card)
                },
                onToggleAllTargets: {
                    container.toggleAllTargets(for: card)
                },
                actionButtonTitle: Self.importActionTitle(for: card, localized: { key in t(key) }),
                actionButtonHelpText: Self.importActionHelpText(
                    for: card,
                    activeImportDisabledReason: nil,
                    localized: { key in t(key) }
                ),
                actionButtonIcon: Self.importActionIcon(for: card),
                isActionButtonDisabled: Self.importActionIsDisabled(
                    for: card,
                    isAnotherImportRunning: false
                ),
                onActionButton: {
                    Task {
                        await container.handleImportAction(for: card)
                    }
                },
                onRetryConfiguration: {
                    container.retryConfiguration(for: card)
                },
                groupTagItems: [],
                groupTagSuggestions: [],
                canCreateGroupTag: false,
                canDeleteGroupTags: false,
                onCreateGroupTag: nil,
                onDeleteGroupTag: nil,
                onSelectGroupTag: nil,
                recommendationBadgeItems: card.recommendationBadgeItems,
                recommendationDescription: card.recommendationDescription
            )

            let matchedCandidate = card.provider == "local" ? container.matchingExternalCandidate(for: card) : nil
            let showsVersionChoice = card.localValidationStatus != nil
                && (card.localChoices.count > 1 || card.localValidationStatus == "version-conflict")
            if showsVersionChoice || matchedCandidate != nil {
                localDiscoveryCardFooter(for: card, candidate: matchedCandidate, showsVersionChoice: showsVersionChoice)
            }
        }
    }

    private func localDiscoveryCardFooter(
        for card: ImportViewModel.Card,
        candidate: SourceManagement.ExternalSkillCandidate?,
        showsVersionChoice: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let candidate {
                HStack(spacing: 6) {
                    Text(t("import.local.external.agent_count", candidate.observedTargets.count))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                    if let sharedRoot = candidate.sharedRoots.first {
                        Text("·")
                            .font(.system(size: 10))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                        Text(t("home.external_takeover.shared_root", Self.abbreviateHomePath(sharedRoot)))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }

            if showsVersionChoice {
                HStack(spacing: 6) {
                    Circle()
                        .fill(
                            card.localValidationStatus == "version-conflict"
                                ? AppTheme.statusWarning(for: theme)
                                : AppTheme.textMuted(for: theme)
                        )
                        .frame(width: 6, height: 6)
                    Text(t(Self.localValidationStatusTextKey(for: card.localValidationStatus)))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .fixedSize(horizontal: false, vertical: true)
                }

                if card.localChoices.count > 1 {
                    Picker("", selection: localChoiceSelection(for: card)) {
                        ForEach(card.localChoices) { choice in
                            Text(localChoiceTitle(choice)).tag(choice.id)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .environment(\.colorScheme, theme == .dark ? .dark : .light)
                }
            }

            if let candidate, !card.isInstalledLocally {
                HStack(spacing: 8) {
                    Button {
                        Task { await container.observeExternalCandidate(candidate) }
                    } label: {
                        Text(t("home.external_takeover.observe"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(AppTheme.textPrimary(for: theme))
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background(AppTheme.toolbarButtonBackground(for: theme))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay {
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                            }
                    }
                    .buttonStyle(.plain)

                    Button {
                        container.ignoreExternalCandidate(candidate)
                    } label: {
                        Text(t("home.external_takeover.ignore"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                            .padding(.horizontal, 6)
                            .frame(height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 0)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.surface(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private func localChoiceSelection(for card: ImportViewModel.Card) -> Binding<String> {
        Binding(
            get: {
                container.selectedLocalChoice(for: card)?.id ?? card.localChoices.first?.id ?? "local"
            },
            set: { choiceId in
                container.setLocalChoice(choiceId, for: card)
            }
        )
    }

    private func localChoiceTitle(_ choice: LocalImportChoice) -> String {
        let key = "import.local.choice.\(choice.id)"
        let localized = t(key)
        return localized == key ? choice.label : localized
    }

    private func displayMode(for card: ImportViewModel.Card) -> GroupCardDisplayMode {
        if !card.recommendationBadgeItems.isEmpty || card.recommendationDescription != nil {
            return .importRecommendation
        }
        return .importSearch
    }

    private func importCardModel(for card: ImportViewModel.Card) -> GroupCardModel {
        let draft = container.draft(for: card)
        let selectedSkillIds = Set(ImportSkillSelectionResolver.selectedSkillIds(for: card.skills, draft: draft))
        let enabledTargetIds = Set(draft.enabledTargetIds)

        return GroupCardModel(
            id: card.id,
            title: card.title,
            byline: card.subtitle,
            headerMetaLine: card.headerMetaLine,
            groupPath: nil,
            sourceKind: "import-preview",
            sourceLocator: card.locator,
            isPinned: false,
            health: card.securityScan?.requiresReview == true ? "PARTIAL" : "DISCOVER",
            warningCount: card.securityScan?.warningCount ?? 0,
            errorCount: 0,
            skillSelection: importSelectionState(allIds: card.skills.map(\.id), selectedIds: Array(selectedSkillIds)),
            targetSelection: importSelectionState(allIds: card.targets.map(\.id), selectedIds: draft.enabledTargetIds),
            stats: GroupCardStats(
                downloadCount: card.stats.downloadCount,
                starCount: card.stats.starCount,
                githubURL: card.stats.githubURL,
                localPath: nil
            ),
            skillsLoading: card.skillsLoading,
            targetsLoading: card.targetsLoading,
            skills: card.skills.map { skill in
                GroupCardSkill(
                    id: skill.id,
                    label: skill.title,
                    description: skill.summary,
                    isEnabled: selectedSkillIds.contains(skill.id),
                    highlightQuery: skill.highlightQuery
                )
            },
            targets: card.targets.map { target in
                GroupCardTarget(
                    id: target.id,
                    label: targetLabel(target.id),
                    shortLabel: String(targetLabel(target.id).prefix(2)).uppercased(),
                    isEnabled: enabledTargetIds.contains(target.id)
                )
            },
            saveState: container.configurationSaveState(for: card)
        )
    }

    private func importSelectionState(allIds: [String], selectedIds: [String]) -> SelectionState {
        guard !allIds.isEmpty else { return .empty }
        let selected = Set(selectedIds)
        let selectedCount = allIds.filter { selected.contains($0) }.count

        switch selectedCount {
        case 0:
            return .empty
        case allIds.count:
            return .full
        default:
            return .partial
        }
    }

    static func importActionIsDisabled(
        for card: ImportViewModel.Card,
        draft: ImportDraftState? = nil,
        isAnotherImportRunning: Bool = false
    ) -> Bool {
        // isAnotherImportRunning is ignored: Group Operation Queue allows multi-enqueue.
        _ = isAnotherImportRunning
        return card.isInstalledLocally
            || card.requiresLocalVariantSelection
            || card.preparationStatus == "preparing"
    }

    static func importActionIcon(for card: ImportViewModel.Card) -> ActionIcon {
        if card.isInstalledLocally {
            return .checkmark
        }
        switch card.preparationStatus {
        case "timeout":
            return .timeout
        case "failed", "stale":
            return .failure
        default:
            return .import
        }
    }

    static func importActionTitle(
        for card: ImportViewModel.Card,
        localized: (String) -> String
    ) -> String? {
        if card.isInstalledLocally {
            return localized("group_card.action.installed")
        }
        if card.requiresLocalVariantSelection {
            return localized("import.local.action.choose_version")
        }
        if card.preparationStatus == "preparing" {
            return localized("import.action.preparing")
        }
        if card.preparationStatus == "failed"
            || card.preparationStatus == "stale"
            || card.preparationStatus == "timeout" {
            return localized("import.action.retry_prepare")
        }
        return nil
    }

    static func importActionHelpText(
        for card: ImportViewModel.Card,
        activeImportDisabledReason: String?,
        localized: (String) -> String
    ) -> String? {
        if let actionTitle = importActionTitle(for: card, localized: localized) {
            return actionTitle
        }
        return activeImportDisabledReason
    }

    static func localValidationStatusTextKey(for status: String?) -> String {
        switch status {
        case "version-conflict":
            return "import.local.status.version_conflict"
        case "valid":
            return "import.local.status.matched_origin"
        default:
            return "import.local.status.local_only"
        }
    }

    private static func abbreviateHomePath(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home {
            return "~"
        }
        if path.hasPrefix(home + "/") {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }

    private func emptyState(title: String, subtitle: String, chromed: Bool = true) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
            Text(subtitle)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(AppTheme.textMuted(for: theme))
        }
        .frame(maxWidth: .infinity, minHeight: 200)
        .modifier(EmptyStateChrome(theme: theme, enabled: chromed))
    }

    @ViewBuilder
    private func actionIcon(_ icon: ActionIcon, size: CGFloat, foreground: NSColor? = nil) -> some View {
        if let foreground, let image = icon.symbolImage(size: size, foreground: foreground) {
            Image(nsImage: image)
                .renderingMode(.original)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
        } else if let image = icon.image(size: size) {
            Image(nsImage: image)
                .renderingMode(.template)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            Color.clear.frame(width: size, height: size)
        }
    }

    private func t(_ key: String, _ arguments: CVarArg...) -> String {
        L10n.string(key, locale: locale, arguments: arguments)
    }

    private func targetLabel(_ targetId: String) -> String {
        container.targetLabel(for: targetId)
    }
}

extension ImportScreen {
    enum LoadingPresentationStyle: Equatable {
        case none
        case spinner
    }

    static func needsSkillDetailsPrefetch(for card: ImportViewModel.Card) -> Bool {
        card.provider != "local" && card.needsSkillDetails
    }

    static func skillDetailsPrefetchTaskKey(for card: ImportViewModel.Card) -> String {
        "\(card.id)|\(card.locator)|\(needsSkillDetailsPrefetch(for: card))"
    }

    static func loadingPresentationStyle(
        searchPhase: ImportLoadPhase,
        cardCount: Int
    ) -> LoadingPresentationStyle {
        guard case .loading = searchPhase, cardCount == 0 else {
            return .none
        }
        return .spinner
    }

    static func showsResultsHeader(searchPhase: ImportLoadPhase, cardCount: Int) -> Bool {
        false
    }

    static func usesChromedEmptyState(
        searchPhase: ImportLoadPhase,
        cardCount: Int
    ) -> Bool {
        false
    }

    static func usesChromedLoadingState(
        searchPhase: ImportLoadPhase,
        cardCount: Int
    ) -> Bool {
        false
    }

    static func usesCenteredStandaloneState(
        searchPhase: ImportLoadPhase,
        cardCount: Int
    ) -> Bool {
        cardCount == 0
    }
}
