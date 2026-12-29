import AppKit
import SwiftUI
import UniformTypeIdentifiers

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
        let isLocalFolderSubMode = isLocalScanMode && container.localSubMode == .importFolder
        let totalVisibleItemCount = displayedCards.count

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
                } else if isLocalScanMode && !isLocalFolderSubMode && Self.usesCenteredStandaloneState(searchPhase: searchPhase, cardCount: totalVisibleItemCount) {
                    centeredStateContent(
                        searchPhase: searchPhase,
                        submittedQuery: submittedQuery,
                        isLocalScanMode: true
                    )
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                } else if isLocalFolderSubMode && container.localFolderPreviewCard(locale: locale) == nil {
                    localFolderSubModeContent(importPhases: importPhases)
                        .padding(16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 14) {
                            if isLocalFolderSubMode {
                                localFolderUtilityStrip
                                localFolderSubModeContent(importPhases: importPhases)
                            } else if isLocalScanMode {
                                localScanSectionsBody(
                                    cards: displayedCards,
                                    importPhases: importPhases
                                )
                            } else if !displayedCards.isEmpty {
                                contentBody(
                                    cards: displayedCards,
                                    importPhases: importPhases,
                                    isLocalScanMode: false
                                )
                            }
                        }
                        .padding(16)
                    }
                    .scrollIndicators(.never)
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

            if let confirmation = screenState.driftConfirmation {
                ZStack {
                    Color.black.opacity(theme == .dark ? 0.35 : 0.18)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            container.cancelDriftConfirmation()
                        }

                    driftConfirmationDialog(confirmation)
                        .frame(maxWidth: 440)
                        .shadow(color: AppTheme.softShadow(for: theme), radius: 18, y: 8)
                }
                .transition(.opacity)
                .zIndex(61)
            }

            if let batchReview = screenState.batchReviewConfirmation {
                ZStack {
                    Color.black.opacity(theme == .dark ? 0.35 : 0.18)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            container.cancelBatchReviewConfirmation()
                        }

                    batchReviewConfirmationDialog(batchReview)
                        .frame(maxWidth: 480)
                        .shadow(color: AppTheme.softShadow(for: theme), radius: 18, y: 8)
                }
                .transition(.opacity)
                .zIndex(62)
            }
        }
    }

    @ViewBuilder
    private var localFolderUtilityStrip: some View {
        if let onChooseLocalDirectory {
            HStack {
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Button(action: onChooseLocalDirectory) {
                        HStack(spacing: 5) {
                            actionIcon(.importLocal, size: 12)
                                .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                            Text(t("import.local.choose_folder"))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 11)
                        .frame(height: 30)
                        .background(AppTheme.surface(for: theme))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                        }
                    }
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: true, vertical: false)
                    .help(t("import.local.button.help"))
                }
                .frame(maxWidth: gridFrameWidth, alignment: .trailing)
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder
    private func localScanSectionsBody(
        cards: [ImportViewModel.Card],
        importPhases: [String: GroupOperationQueue.Phase]
    ) -> some View {
        let overlapCards = cards.filter(\.isOverlapWithManagedGroup)
        let newCards = cards.filter { !$0.isOverlapWithManagedGroup }

        VStack(alignment: .leading, spacing: 22) {
            if !overlapCards.isEmpty {
                localScanSection(
                    title: t("import.local.section.overlap"),
                    cards: overlapCards,
                    isOverlap: true,
                    importPhases: importPhases
                )
            }
            if !newCards.isEmpty {
                localScanSection(
                    title: t("import.local.section.new"),
                    cards: newCards,
                    isOverlap: false,
                    importPhases: importPhases
                )
            }
        }
    }

    @ViewBuilder
    private func localScanSection(
        title: String,
        cards: [ImportViewModel.Card],
        isOverlap: Bool,
        importPhases: [String: GroupOperationQueue.Phase]
    ) -> some View {
        let selectableCards = container.selectableLocalScanCards(from: cards)
        let selectedCards = container.selectedLocalScanCards(from: cards)
        let cleanableCards = isOverlap ? container.cleanableOverlapCards(from: cards) : []
        let primaryReadyCards = container.actionablePrimaryLocalScanCards(from: cards)
        let isAllSelected = container.isAllLocalScanCardsSelected(from: cards)
        let hasSelection = !selectedCards.isEmpty
        let isBatchBusy = screenState.isRunningLocalScanBatch
        let canAct = hasSelection && !isBatchBusy
        let canCleanup = !cleanableCards.isEmpty && !isBatchBusy
        let canPrimaryAct = !primaryReadyCards.isEmpty && !isBatchBusy

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Text(title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary(for: theme))
                            .lineLimit(1)
                        Text("\(cards.count)")
                            .font(.system(size: 11.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                    }
                    .fixedSize(horizontal: true, vertical: false)

                    if !selectableCards.isEmpty {
                        Button {
                            container.toggleSelectAllLocalScanCards(from: cards)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: isAllSelected ? "checkmark.square.fill" : (hasSelection ? "minus.square.fill" : "square"))
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(
                                        hasSelection
                                            ? AppTheme.brand(for: accent, in: theme)
                                            : AppTheme.textMuted(for: theme)
                                    )
                                Text(t("import.local.batch.select_all"))
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(AppTheme.textMuted(for: theme))
                                if hasSelection {
                                    Text(t("import.local.batch.selected_count", selectedCards.count, selectableCards.count))
                                        .font(.system(size: 11, weight: .regular))
                                        .monospacedDigit()
                                        .foregroundStyle(AppTheme.textMuted(for: theme))
                                }
                            }
                            .padding(.horizontal, 6)
                            .frame(height: 28)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isBatchBusy)
                        .fixedSize(horizontal: true, vertical: false)
                    }

                    Spacer(minLength: 8)

                    if !selectableCards.isEmpty {
                        Button {
                            Task {
                                await container.ignoreSelectedLocalScanCards(from: cards)
                            }
                        } label: {
                            Text(
                                hasSelection
                                    ? t("import.local.batch.ignore_count", selectedCards.count)
                                    : t("import.local.batch.ignore")
                            )
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(
                                hasSelection
                                    ? AppTheme.textPrimary(for: theme)
                                    : AppTheme.textMuted(for: theme).opacity(0.6)
                            )
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(AppTheme.surface(for: theme))
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                            .overlay {
                                RoundedRectangle(cornerRadius: 7)
                                    .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(!canAct)
                        .fixedSize(horizontal: true, vertical: false)

                        if isOverlap {
                            let isCleaningNow = isBatchBusy && screenState.localScanBatchAction == .cleanup
                            Button {
                                Task {
                                    await container.cleanupSelectedOverlapCards(from: cards)
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    if isCleaningNow {
                                        ProgressView()
                                            .controlSize(.mini)
                                            .scaleEffect(0.75)
                                    }
                                    Text(
                                        isCleaningNow
                                            ? t(
                                                "import.local.batch.cleaning_progress",
                                                screenState.localScanBatchCompletedCount,
                                                max(1, screenState.localScanBatchTotalCount)
                                            )
                                            : (!cleanableCards.isEmpty
                                                ? t("import.local.batch.cleanup_count", cleanableCards.count)
                                                : t("import.local.batch.cleanup"))
                                    )
                                }
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(
                                    (canCleanup || isCleaningNow)
                                        ? AppTheme.textPrimary(for: theme)
                                        : AppTheme.textMuted(for: theme).opacity(0.6)
                                )
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .frame(height: 28)
                                .background(AppTheme.surface(for: theme))
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 7)
                                        .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(!canCleanup)
                            .fixedSize(horizontal: true, vertical: false)
                            .help(
                                (hasSelection && cleanableCards.isEmpty)
                                    ? t("import.local.batch.cleanup_disabled_drift_help")
                                    : t("import.local.batch.cleanup_help")
                            )
                        }

                        let isPrimaryRunningNow = isBatchBusy
                            && ((isOverlap && screenState.localScanBatchAction == .takeover)
                                || (!isOverlap && screenState.localScanBatchAction == .import))
                        Button {
                            Task {
                                await container.importSelectedLocalScanCards(from: cards, isOverlap: isOverlap)
                            }
                        } label: {
                            HStack(spacing: 5) {
                                if isPrimaryRunningNow {
                                    ProgressView()
                                        .controlSize(.mini)
                                        .scaleEffect(0.75)
                                        .tint(AppTheme.pageBackground(for: theme))
                                }
                                Text(
                                    isPrimaryRunningNow
                                        ? t(
                                            isOverlap
                                                ? "import.local.batch.taking_over_progress"
                                                : "import.local.batch.importing_progress",
                                            screenState.localScanBatchCompletedCount,
                                            max(1, screenState.localScanBatchTotalCount)
                                        )
                                        : (isOverlap
                                            ? (!primaryReadyCards.isEmpty
                                                ? t("import.local.batch.takeover_count", primaryReadyCards.count)
                                                : t("import.local.batch.takeover"))
                                            : (!primaryReadyCards.isEmpty
                                                ? t("import.local.batch.import_count", primaryReadyCards.count)
                                                : t("import.local.batch.import")))
                                )
                            }
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(AppTheme.pageBackground(for: theme))
                            .lineLimit(1)
                            .padding(.horizontal, 11)
                            .frame(height: 28)
                            .background(
                                AppTheme.brand(for: accent, in: theme)
                                    .opacity((canPrimaryAct || isPrimaryRunningNow) ? 1.0 : 0.42)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                        .disabled(!canPrimaryAct)
                        .fixedSize(horizontal: true, vertical: false)
                        .help(t(isOverlap ? "import.local.batch.takeover_help" : "import.local.discovery.manage_help"))
                    }
                }
                .frame(maxWidth: gridFrameWidth, alignment: .leading)
                Spacer(minLength: 0)
            }

            contentBody(
                cards: cards,
                importPhases: importPhases,
                isLocalScanMode: true
            )
        }
    }

    @ViewBuilder
    private func localFolderSubModeContent(
        importPhases: [String: GroupOperationQueue.Phase]
    ) -> some View {
        let previewPhase = container.localFolderPreviewPhase
        if let folderCard = container.localFolderPreviewCard(locale: locale) {
            if case .failed(let message) = previewPhase, folderCard.skills.isEmpty {
                emptyState(
                    title: t("import.failed.title"),
                    subtitle: message.resolve(locale: locale),
                    chromed: false
                )
            } else {
                HStack {
                    Spacer(minLength: 0)
                    LazyVGrid(columns: gridColumns, spacing: 12) {
                        localFolderCard(folderCard, phase: importPhases[folderCard.id])
                    }
                    .frame(maxWidth: gridFrameWidth, alignment: .center)
                    Spacer(minLength: 0)
                }
            }
        } else if case .loading = previewPhase {
            importLoadingIndicator
        } else if case .failed(let message) = previewPhase {
            emptyState(
                title: t("import.failed.title"),
                subtitle: message.resolve(locale: locale),
                chromed: false
            )
        } else {
            localFolderChooserEmptyState
        }
    }

    private var localFolderChooserEmptyState: some View {
        HStack {
            Spacer(minLength: 0)
            VStack(spacing: 10) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                Text(t("import.local.folder.empty.title"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                Text(t("import.local.folder.empty.subtitle"))
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .multilineTextAlignment(.center)
                if let onChooseLocalDirectory {
                    Button(action: onChooseLocalDirectory) {
                        Text(t("import.local.choose_folder"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AppTheme.pageBackground(for: theme))
                            .padding(.horizontal, 14)
                            .frame(height: 30)
                            .background(AppTheme.brand(for: accent, in: theme))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
            }
            .padding(24)
            .frame(maxWidth: min(gridFrameWidth, 460), minHeight: 220)
            .background(AppTheme.surface(for: theme))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(AppTheme.cardBorder(for: theme), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            }
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                handleFolderDrop(providers: providers)
            }
            Spacer(minLength: 0)
        }
    }

    private func handleFolderDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let resolvedURL: URL?
            if let data = item as? Data {
                resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
            } else if let url = item as? URL {
                resolvedURL = url
            } else if let path = item as? String {
                resolvedURL = URL(fileURLWithPath: path)
            } else {
                resolvedURL = nil
            }
            guard let url = resolvedURL else { return }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else { return }
            Task { @MainActor in
                await container.chooseLocalFolder(url.path)
            }
        }
        return true
    }

    private func localFolderCard(
        _ card: ImportViewModel.Card,
        phase: GroupOperationQueue.Phase?
    ) -> some View {
        let isQueued = phase == .queued
        let isRunning = phase == .running
        let selectedMode = container.folderLocalMode
        let duplicateCount = card.duplicateLeafs.count
        let duplicateNotice: String? = duplicateCount > 0
            ? t("import.local.folder.duplicate_leafs", duplicateCount)
            : nil
        let duplicateHelp: String? = duplicateCount > 0
            ? card.duplicateLeafs.map { "\($0.path) → \($0.keptPath)" }.joined(separator: "\n")
            : nil
        let actionTitle: String = {
            if card.isInstalledLocally {
                return t("group_card.action.installed")
            }
            return selectedMode == .live
                ? t("import.local.action.connect")
                : t("group_card.action.import")
        }()

        let footer = SharedGroupCard.EmbeddedSegmentFooterConfig(
            selectedOptionId: selectedMode.rawValue,
            options: [
                .init(id: LocalImportMode.live.rawValue, title: t("import.local.mode.live")),
                .init(id: LocalImportMode.copy.rawValue, title: t("import.local.mode.copy")),
            ],
            noticeText: duplicateNotice,
            noticeHelpText: duplicateHelp,
            noticeIsWarning: false
        )

        var cardModel = importCardModel(for: card)
        cardModel = GroupCardModel(
            id: cardModel.id,
            title: cardModel.title,
            byline: cardModel.byline,
            headerMetaLine: Self.abbreviateHomePath(card.locator),
            groupPath: card.locator,
            sourceKind: "local",
            sourceLocator: cardModel.sourceLocator,
            isPinned: false,
            health: cardModel.health,
            warningCount: cardModel.warningCount,
            errorCount: 0,
            skillSelection: cardModel.skillSelection,
            targetSelection: cardModel.targetSelection,
            stats: GroupCardStats(
                downloadCount: nil,
                starCount: nil,
                githubURL: nil,
                localPath: card.locator
            ),
            skillsLoading: cardModel.skillsLoading,
            targetsLoading: cardModel.targetsLoading,
            skills: cardModel.skills,
            targets: cardModel.targets,
            saveState: cardModel.saveState,
            localMode: selectedMode.rawValue,
            availability: card.availability,
            duplicateLeafs: card.duplicateLeafs
        )

        let cardId = card.id
        return SharedGroupCard(
            card: cardModel,
            theme: theme,
            accent: accent,
            displayMode: .localDiscovery,
            clickPolicy: .importSearch,
            skillsCollapsed: false,
            isUpdating: isRunning,
            isQueued: isQueued,
            onOpen: nil,
            onUpdate: {},
            onTogglePinned: {},
            onDelete: {},
            onToggleSkill: { skillId, enabled in
                let latest = container.latestCard(id: cardId, fallback: card)
                container.setSkill(skillId, enabled: enabled, for: latest)
            },
            onToggleAllSkills: {
                let latest = container.latestCard(id: cardId, fallback: card)
                container.toggleAllSkills(for: latest)
            },
            onToggleTarget: { targetId, enabled, _ in
                let latest = container.latestCard(id: cardId, fallback: card)
                container.handleTargetToggle(targetId, enabled: enabled, for: latest)
            },
            onToggleAllTargets: {
                let latest = container.latestCard(id: cardId, fallback: card)
                container.toggleAllTargets(for: latest)
            },
            actionButtonTitle: actionTitle,
            actionButtonHelpText: actionTitle,
            actionButtonIcon: card.isInstalledLocally ? .checkmark : .import,
            isActionButtonDisabled: Self.importActionIsDisabled(for: card),
            onActionButton: {
                let latest = container.latestCard(id: cardId, fallback: card)
                Task { await container.handleImportAction(for: latest) }
            },
            embeddedSegmentFooter: footer,
            onSelectEmbeddedSegment: { rawValue in
                if let nextMode = LocalImportMode(rawValue: rawValue) {
                    container.setFolderLocalMode(nextMode)
                }
            },
            onRetryConfiguration: {
                let latest = container.latestCard(id: cardId, fallback: card)
                container.retryConfiguration(for: latest)
            },
            headerMetaHelpText: card.locator,
            statusBadgeDetail: statusBadgeDetail(for: card),
            onInspectStatusBadge: (container.effectiveSecurityScan(for: card)?.warningCount ?? 0) > 0
                || container.effectiveSecurityScan(for: card)?.requiresReview == true
                ? {
                    let latest = container.latestCard(id: cardId, fallback: card)
                    container.openSecurityReview(for: latest)
                }
                : nil
        )
        .equatable()
    }

    private func batchReviewConfirmationDialog(_ review: LocalScanBatchReviewConfirmation) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppTheme.statusWarning(for: theme))
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("import.local.batch_review.title", review.items.count))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                    Text(t("import.local.batch_review.subtitle"))
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                }
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(review.items) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.cardTitle)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary(for: theme))
                            if item.warningCount > 0 {
                                Text(t("import.local.batch_review.security_line", item.warningCount))
                                    .font(.system(size: 11, weight: .regular))
                                    .foregroundStyle(AppTheme.statusWarning(for: theme))
                            }
                            if !item.driftedSkillTitles.isEmpty {
                                Text(t("import.local.batch_review.drift_line", item.driftedSkillTitles.joined(separator: "、")))
                                    .font(.system(size: 11, weight: .regular))
                                    .foregroundStyle(AppTheme.textMuted(for: theme))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(9)
                        .background(AppTheme.pageBackground(for: theme))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                }
            }
            .frame(maxHeight: 220)

            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button {
                    container.cancelBatchReviewConfirmation()
                } label: {
                    Text(t("import.local.drift.cancel"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(AppTheme.surface(for: theme))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .overlay {
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                        }
                }
                .buttonStyle(.plain)

                Button {
                    container.confirmBatchReviewConfirmation()
                } label: {
                    Text(t("import.local.batch_review.confirm"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.pageBackground(for: theme))
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .background(AppTheme.brand(for: accent, in: theme))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .background(AppTheme.surface(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.75)
        }
    }

    private func driftConfirmationDialog(_ confirmation: LocalScanDriftConfirmation) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppTheme.statusWarning(for: theme))
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("import.local.drift.title"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                    Text(confirmation.cardTitle)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .lineLimit(1)
                }
            }

            Text(t("import.local.drift.body", confirmation.driftedSkillTitles.joined(separator: "、")))
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button {
                    container.cancelDriftConfirmation()
                } label: {
                    Text(t("import.local.drift.cancel"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(AppTheme.surface(for: theme))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .overlay {
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                        }
                }
                .buttonStyle(.plain)

                Button {
                    container.confirmDriftConfirmation()
                } label: {
                    Text(t("import.local.drift.confirm"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.pageBackground(for: theme))
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .background(AppTheme.brand(for: accent, in: theme))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .background(AppTheme.surface(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.75)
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

            if let scan = container.effectiveSecurityScan(for: card) {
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

                    let warningFindings = scan.findings.filter { $0.level == "warning" }
                    let displayFindings = warningFindings.isEmpty && scan.coverage == "partial"
                        ? scan.findings
                        : warningFindings
                    if displayFindings.isEmpty {
                        Text(t("security.scan.review_hint"))
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(displayFindings.prefix(5)) { finding in
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(SecurityFindingKindLocalizer.localizedLabel(for: finding.kind, locale: locale))
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(AppTheme.statusWarning(for: theme))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(AppTheme.statusWarning(for: theme).opacity(theme == .dark ? 0.20 : 0.14))
                                                .clipShape(Capsule())
                                            Text(finding.line > 0 ? "\(finding.file):\(finding.line)" : finding.file)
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
                                if scan.warningCount > displayFindings.prefix(5).count {
                                    Text(t("security.scan.more_findings", scan.warningCount - displayFindings.prefix(5).count))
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

                if container.effectiveSecurityScan(for: card)?.status != "failed" {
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
                chromed: Self.usesChromedEmptyState(searchPhase: searchPhase, cardCount: 0),
                actionTitle: t("import.mode.local_import"),
                onAction: { container.selectLocalImportMode() }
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
        importPhases: [String: GroupOperationQueue.Phase],
        isLocalScanMode: Bool = false
    ) -> some View {
        HStack {
            Spacer(minLength: 0)
            LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(cards) { card in
                    if isLocalScanMode {
                        localDiscoveryCard(
                            card,
                            phase: screenState.localScanCardPhases[card.id] ?? importPhases[card.id]
                        )
                    } else {
                        importCard(card, phase: importPhases[card.id])
                            .task(id: Self.skillDetailsPrefetchTaskKey(for: card)) {
                                guard Self.needsSkillDetailsPrefetch(for: card) else {
                                    return
                                }
                                await container.prefetchGroupSkillDetailsIfNeeded(card.id)
                            }
                    }
                }
            }
            .frame(maxWidth: gridFrameWidth, alignment: .center)
            Spacer(minLength: 0)
        }
    }

    private func localDiscoveryCard(
        _ card: ImportViewModel.Card,
        phase: GroupOperationQueue.Phase?
    ) -> some View {
        let isQueued = phase == .queued
        let isRunning = phase == .running
        let matchedCandidates = container.matchingExternalCandidates(for: card)
        let draft = container.draft(for: card)
        let selectedSkillIds = Set(ImportSkillSelectionResolver.selectedSkillIds(for: card.skills, draft: draft))
        let enabledTargetIds = Set(draft.enabledTargetIds)
        let allPaths: [String] = {
            let occurrencePaths = card.localDetectedSkills.flatMap(\.entryPaths)
            if !occurrencePaths.isEmpty {
                return Array(NSOrderedSet(array: occurrencePaths)) as? [String] ?? occurrencePaths
            }
            let candidatePaths = matchedCandidates.map(\.path)
            if !candidatePaths.isEmpty {
                return Array(NSOrderedSet(array: candidatePaths)) as? [String] ?? candidatePaths
            }
            return card.locator.isEmpty ? [] : [card.locator]
        }()
        let primaryPath = allPaths.first ?? matchedCandidates.flatMap(\.sharedRoots).first
        let provenanceSubtitle = localScanProvenanceSubtitle(for: card)
        let descriptionText = provenanceSubtitle
            ?? matchedCandidates.first?.description.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
            ?? card.skills.first?.summary.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        let showsVersionChoice = card.localValidationStatus != nil
            && (card.localChoices.count > 1 || card.localValidationStatus == "version-conflict")
        let pathMetaLine: String? = primaryPath.map { path in
            let abbreviated = Self.abbreviateHomePath(path)
            return allPaths.count > 1
                ? t("import.local.discovery.multi_paths", allPaths.count, abbreviated)
                : abbreviated
        }
        let pathHelpText: String? = allPaths.isEmpty
            ? nil
            : allPaths.map(Self.abbreviateHomePath).joined(separator: "\n")

        let effectiveScan = container.effectiveSecurityScan(for: card)
        let cardModel = GroupCardModel(
            id: card.id,
            title: card.title,
            byline: descriptionText,
            headerMetaLine: pathMetaLine,
            groupPath: primaryPath,
            sourceKind: "local-discovery",
            sourceLocator: card.locator,
            isPinned: false,
            health: effectiveScan?.requiresReview == true ? "PARTIAL" : "DISCOVER",
            warningCount: effectiveScan?.warningCount ?? 0,
            errorCount: effectiveScan?.status == "failed" ? 1 : 0,
            skillSelection: importSelectionState(allIds: card.skills.map(\.id), selectedIds: Array(selectedSkillIds)),
            targetSelection: importSelectionState(allIds: card.targets.map(\.id), selectedIds: draft.enabledTargetIds),
            stats: GroupCardStats(
                downloadCount: nil,
                starCount: nil,
                githubURL: nil,
                localPath: primaryPath
            ),
            skillsLoading: card.skillsLoading,
            targetsLoading: false,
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
            saveState: container.configurationSaveState(for: card),
            localMode: card.localMode,
            availability: card.availability,
            duplicateLeafs: card.duplicateLeafs
        )

        let isL1InstalledMatch = card.localProvenance?.tier == "L1"
            || card.localProvenance?.tier == "L1-installed"
        let isActionDisabled = card.isInstalledLocally
            || screenState.isRunningLocalScanBatch
            || (!card.skills.isEmpty && selectedSkillIds.isEmpty)
            || draft.enabledTargetIds.isEmpty
            || effectiveScan?.status == "failed"
            || (card.requiresLocalVariantSelection && container.selectedLocalChoice(for: card) == nil)
        let resolvableGitLocator = LocalScanTakeoverMode.resolvableGitLocator(from: card.localProvenance)
        let gitRepoLabel: String? = {
            guard !isL1InstalledMatch, let locator = resolvableGitLocator else { return nil }
            if let label = card.localProvenance?.label?.nonEmpty {
                return label
            }
            return locator
        }()
        let footerNoticeText: String? = {
            if let gitRepoLabel {
                return t("import.local.provenance.auto_git_link", gitRepoLabel)
            }
            return card.localAutoTag.map { t("import.local.provenance.auto_tag", $0) }
        }()
        let embeddedFooter: SharedGroupCard.EmbeddedSegmentFooterConfig? =
            (showsVersionChoice || footerNoticeText != nil)
            ? SharedGroupCard.EmbeddedSegmentFooterConfig(
                selectedOptionId: "",
                options: [],
                noticeText: footerNoticeText,
                noticeHelpText: resolvableGitLocator,
                noticeIsWarning: false,
                versionChoices: showsVersionChoice
                    ? card.localChoices.map { choice in
                        SharedGroupCard.LocalDiscoveryFooterConfig.VersionChoice(
                            id: choice.id,
                            title: localChoiceTitle(choice)
                        )
                    }
                    : [],
                selectedChoiceId: container.selectedLocalChoice(for: card)?.id,
                statusText: showsVersionChoice ? t(Self.localValidationStatusTextKey(for: card.localValidationStatus)) : nil,
                isConflict: card.localValidationStatus == "version-conflict"
            )
            : nil

        let isChecked = container.isLocalScanCardSelected(card.id)

        return SharedGroupCard(
            card: cardModel,
            theme: theme,
            accent: accent,
            displayMode: .localDiscovery,
            clickPolicy: .importSearch,
            skillsCollapsed: false,
            isUpdating: isRunning,
            isQueued: isQueued,
            onOpen: nil,
            onUpdate: {},
            onTogglePinned: {},
            onDelete: {},
            onToggleSkill: { skillId, enabled in
                let latest = container.latestCard(id: card.id, fallback: card)
                container.setSkill(skillId, enabled: enabled, for: latest)
            },
            onToggleAllSkills: {
                let latest = container.latestCard(id: card.id, fallback: card)
                container.toggleAllSkills(for: latest)
            },
            onToggleTarget: { targetId, enabled, _ in
                let latest = container.latestCard(id: card.id, fallback: card)
                container.handleTargetToggle(targetId, enabled: enabled, for: latest)
            },
            onToggleAllTargets: {
                let latest = container.latestCard(id: card.id, fallback: card)
                container.toggleAllTargets(for: latest)
            },
            actionButtonTitle: nil,
            actionButtonHelpText: card.isInstalledLocally
                ? t(isL1InstalledMatch ? "import.local.discovery.taken_over_badge" : "import.local.discovery.managed_badge")
                : t("import.local.discovery.manage_help"),
            actionButtonIcon: .checkmark,
            isActionButtonDisabled: isActionDisabled,
            onActionButton: card.isInstalledLocally ? {} : nil,
            selectionChecked: card.isInstalledLocally ? nil : isChecked,
            isSelectionDisabled: isActionDisabled || screenState.isRunningLocalScanBatch,
            onToggleSelection: card.isInstalledLocally
                ? nil
                : {
                    container.toggleLocalScanCardSelection(card.id)
                },
            isAgentsRowDisabled: false,
            embeddedSegmentFooter: embeddedFooter,
            onRetryConfiguration: {
                let latest = container.latestCard(id: card.id, fallback: card)
                container.retryConfiguration(for: latest)
            },
            headerMetaHelpText: pathHelpText,
            statusBadgeDetail: statusBadgeDetail(for: card),
            onSelectLocalChoice: { choiceId in
                let latest = container.latestCard(id: card.id, fallback: card)
                container.setLocalChoice(choiceId, for: latest)
            },
            onInspectStatusBadge: (effectiveScan?.warningCount ?? 0) > 0 || effectiveScan?.requiresReview == true
                ? {
                    let latest = container.latestCard(id: card.id, fallback: card)
                    container.openSecurityReview(for: latest)
                }
                : nil
        )
        .equatable()
    }

    private func localScanProvenanceSubtitle(for card: ImportViewModel.Card) -> String? {
        guard let provenance = card.localProvenance else { return nil }
        switch provenance.tier {
        case "L1", "L1-installed":
            let driftedCount = card.localDetectedSkills.filter { $0.importable && $0.matchKind == "name-drift" }.count
            if let label = provenance.label?.nonEmpty ?? provenance.matchedSourceId?.nonEmpty {
                if driftedCount > 0 {
                    return t("import.local.provenance.l1_takeover_named_drift", label, driftedCount)
                }
                return t("import.local.provenance.l1_takeover_named_exact", label)
            }
            return t("import.local.provenance.l1_takeover")
        case "L2", "L2-installer":
            if provenance.installerKind == "host-app", let label = provenance.label?.nonEmpty {
                return t("import.local.provenance.host_app_named", label)
            }
            if let label = provenance.label?.nonEmpty ?? provenance.installerKind?.nonEmpty {
                return t("import.local.provenance.l2_installer_named", label)
            }
            return t("import.local.provenance.l2_installer")
        case "L3", "L3-git-root":
            if let label = provenance.label?.nonEmpty {
                return t("import.local.provenance.l3_git_named", label)
            }
            return t("import.local.provenance.l3_git")
        case "L5", "L5-unsorted":
            return t("import.local.provenance.l5_unsorted")
        default:
            return provenance.label?.nonEmpty
        }
    }

    private func statusBadgeDetail(for card: ImportViewModel.Card) -> SharedGroupCard.StatusBadgeDetail? {
        guard let scan = container.effectiveSecurityScan(for: card),
              scan.warningCount > 0 || scan.status == "failed" else {
            return nil
        }
        let warningFindings = scan.findings.filter { $0.level == "warning" }
        let lines = warningFindings.prefix(3).map { finding in
            SharedGroupCard.StatusBadgeDetail.FindingLine(
                id: finding.id,
                kindLabel: SecurityFindingKindLocalizer.localizedLabel(for: finding.kind, locale: locale),
                location: finding.line > 0 ? "\(finding.file):\(finding.line)" : finding.file
            )
        }
        return SharedGroupCard.StatusBadgeDetail(
            kind: .security,
            findings: lines,
            isPartialCoverage: scan.coverage == "partial"
        )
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
                    let latest = container.latestCard(id: card.id, fallback: card)
                    container.setSkill(skillId, enabled: enabled, for: latest)
                },
                onToggleAllSkills: {
                    let latest = container.latestCard(id: card.id, fallback: card)
                    container.toggleAllSkills(for: latest)
                },
                onToggleTarget: { targetId, enabled, _ in
                    let latest = container.latestCard(id: card.id, fallback: card)
                    container.handleTargetToggle(targetId, enabled: enabled, for: latest)
                },
                onToggleAllTargets: {
                    let latest = container.latestCard(id: card.id, fallback: card)
                    container.toggleAllTargets(for: latest)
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
                    let latest = container.latestCard(id: card.id, fallback: card)
                    Task {
                        await container.handleImportAction(for: latest)
                    }
                },
                onRetryConfiguration: {
                    let latest = container.latestCard(id: card.id, fallback: card)
                    container.retryConfiguration(for: latest)
                },
                groupTagItems: [],
                groupTagSuggestions: [],
                canCreateGroupTag: false,
                canDeleteGroupTags: false,
                onCreateGroupTag: nil,
                onDeleteGroupTag: nil,
                onSelectGroupTag: nil,
                recommendationBadgeItems: card.recommendationBadgeItems,
                recommendationDescription: card.recommendationDescription,
                statusBadgeDetail: statusBadgeDetail(for: card),
                onInspectStatusBadge: (card.securityScan?.warningCount ?? 0) > 0
                    ? {
                        let latest = container.latestCard(id: card.id, fallback: card)
                        container.openSecurityReview(for: latest)
                    }
                    : nil
            )
            .equatable()
        }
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
            || card.securityScan?.status == "failed"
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

    private func emptyState(
        title: String,
        subtitle: String,
        chromed: Bool = true,
        actionTitle: String? = nil,
        onAction: (() -> Void)? = nil,
        secondaryActionTitle: String? = nil,
        onSecondaryAction: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
            Text(subtitle)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .multilineTextAlignment(.center)
            if actionTitle != nil || secondaryActionTitle != nil {
                HStack(spacing: 8) {
                    if let actionTitle, let onAction {
                        Button(action: onAction) {
                            Text(actionTitle)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                                .padding(.horizontal, 14)
                                .frame(height: 30)
                                .background(AppTheme.surface(for: theme))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                                }
                        }
                        .buttonStyle(.plain)
                    }
                    if let secondaryActionTitle, let onSecondaryAction {
                        Button(action: onSecondaryAction) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(AppTheme.textMuted(for: theme))
                                .frame(width: 30, height: 30)
                                .background(AppTheme.surface(for: theme))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                                }
                        }
                        .buttonStyle(.plain)
                        .help(secondaryActionTitle)
                    }
                }
                .padding(.top, 4)
            }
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
