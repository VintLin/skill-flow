import SwiftUI
import AppKit

private enum GroupCardActionMenuPlacement {
    case above
    case below

    var attachmentAnchor: PopoverAttachmentAnchor {
        switch self {
        case .above:
            return .point(.top)
        case .below:
            return .point(.bottom)
        }
    }

    var arrowEdge: Edge {
        switch self {
        case .above:
            return .bottom
        case .below:
            return .top
        }
    }
}

enum GroupCardActionFrameTracking {
    static func shouldMeasure(isHovered: Bool, isMenuOpen: Bool) -> Bool {
        isHovered || isMenuOpen
    }
}

enum GroupCardScale {
    case home
    case menu

    private var factor: CGFloat {
        switch self {
        case .home: return 1.0
        case .menu: return 0.8
        }
    }

    // Compact density still comes from `factor`, but interactive controls
    // should never shrink below their baseline tappable size.
    private var controlFactor: CGFloat {
        max(1.0, factor)
    }

    var cardInset: CGFloat {
        12 * factor
    }

    var cardSpacing: CGFloat {
        10 * factor
    }

    var titleSize: CGFloat {
        21
    }

    var metaSize: CGFloat {
        12
    }

    var sectionLabelSize: CGFloat {
        12
    }

    var chipHeight: CGFloat {
        34 * controlFactor
    }

    var chipFontSize: CGFloat {
        12
    }

    var targetSize: CGFloat {
        34 * controlFactor
    }

    var targetScrollerHeight: CGFloat {
        max(chipHeight, targetSize)
    }

    var targetFontSize: CGFloat {
        11
    }

    var triStateWidth: CGFloat {
        34 * controlFactor
    }

    var triStateHeight: CGFloat {
        34 * controlFactor
    }

    var triStateFontSize: CGFloat {
        10
    }

    var rowSpacing: CGFloat {
        6 * factor
    }

    var headerSpacing: CGFloat {
        4 * factor
    }

    var sectionTopPadding: CGFloat {
        1.5 * factor
    }

    var sectionHorizontalPadding: CGFloat {
        12 * factor
    }

    var headerBottomSpacing: CGFloat {
        2 * factor
    }

    var sectionCountSize: CGFloat {
        metaSize
    }

    var fadeWidth: CGFloat {
        14 * factor
    }

    var minHeight: CGFloat {
        206 * factor
    }

    var cornerRadius: CGFloat {
        max(6, 10 * factor)
    }

    var shadowRadius: CGFloat {
        16 * factor
    }

    var shadowYOffset: CGFloat {
        0
    }
}

enum GroupCardTagMetrics {
    static let pillHeight: CGFloat = 16
    static let fontSize: CGFloat = 12
    static let iconSize: CGFloat = 7
    static let rowSpacing: CGFloat = 6
    static let inputWidth: CGFloat = 48
    static let horizontalPadding: CGFloat = 0
    static let verticalPadding: CGFloat = 1
    static let hoverEditSpacing: CGFloat = 4
    static let hoverEditButtonWidth: CGFloat = 12
}

enum GroupCardDisplayMode: Equatable {
    enum BusyMessageStyle: Equatable {
        case updating
        case downloading
    }

    case homeComfortable
    case homeCompact
    case menuComfortable
    case menuCompact
    case importSearch
    case importRecommendation
    case localDiscovery

    struct PresentationProfile: Equatable {
        let scale: GroupCardScale
        let showsSubtitle: Bool
        let showsMetaLine: Bool
        let showsSectionTitles: Bool
        let supportsCollapsedSkills: Bool
        let usesPlainPrimaryActionIcon: Bool
        let busyMessageStyle: BusyMessageStyle
        let showsHeaderDivider: Bool
        let showsSummaryDivider: Bool
        let reservesMinimumHeight: Bool
        let showsLoadingStatPlaceholders: Bool
    }

    var presentationProfile: PresentationProfile {
        switch self {
        case .homeComfortable:
            return PresentationProfile(
                scale: .home,
                showsSubtitle: true,
                showsMetaLine: true,
                showsSectionTitles: true,
                supportsCollapsedSkills: false,
                usesPlainPrimaryActionIcon: false,
                busyMessageStyle: .updating,
                showsHeaderDivider: true,
                showsSummaryDivider: true,
                reservesMinimumHeight: true,
                showsLoadingStatPlaceholders: false
            )
        case .homeCompact:
            return PresentationProfile(
                scale: .home,
                showsSubtitle: true,
                showsMetaLine: false,
                showsSectionTitles: false,
                supportsCollapsedSkills: false,
                usesPlainPrimaryActionIcon: false,
                busyMessageStyle: .updating,
                showsHeaderDivider: false,
                showsSummaryDivider: false,
                reservesMinimumHeight: false,
                showsLoadingStatPlaceholders: false
            )
        case .menuComfortable:
            return PresentationProfile(
                scale: .menu,
                showsSubtitle: true,
                showsMetaLine: true,
                showsSectionTitles: false,
                supportsCollapsedSkills: true,
                usesPlainPrimaryActionIcon: false,
                busyMessageStyle: .updating,
                showsHeaderDivider: false,
                showsSummaryDivider: false,
                reservesMinimumHeight: false,
                showsLoadingStatPlaceholders: false
            )
        case .menuCompact:
            return PresentationProfile(
                scale: .menu,
                showsSubtitle: true,
                showsMetaLine: false,
                showsSectionTitles: false,
                supportsCollapsedSkills: true,
                usesPlainPrimaryActionIcon: false,
                busyMessageStyle: .updating,
                showsHeaderDivider: false,
                showsSummaryDivider: false,
                reservesMinimumHeight: false,
                showsLoadingStatPlaceholders: false
            )
        case .importSearch:
            return PresentationProfile(
                scale: .home,
                showsSubtitle: true,
                showsMetaLine: true,
                showsSectionTitles: true,
                supportsCollapsedSkills: false,
                usesPlainPrimaryActionIcon: true,
                busyMessageStyle: .downloading,
                showsHeaderDivider: true,
                showsSummaryDivider: false,
                reservesMinimumHeight: true,
                showsLoadingStatPlaceholders: true
            )
        case .importRecommendation:
            return PresentationProfile(
                scale: .home,
                showsSubtitle: true,
                showsMetaLine: true,
                showsSectionTitles: true,
                supportsCollapsedSkills: false,
                usesPlainPrimaryActionIcon: true,
                busyMessageStyle: .downloading,
                showsHeaderDivider: true,
                showsSummaryDivider: true,
                reservesMinimumHeight: true,
                showsLoadingStatPlaceholders: true
            )
        case .localDiscovery:
            return PresentationProfile(
                scale: .home,
                showsSubtitle: true,
                showsMetaLine: true,
                showsSectionTitles: true,
                supportsCollapsedSkills: false,
                usesPlainPrimaryActionIcon: false,
                busyMessageStyle: .downloading,
                showsHeaderDivider: true,
                showsSummaryDivider: true,
                reservesMinimumHeight: true,
                showsLoadingStatPlaceholders: false
            )
        }
    }

    var isLocalDiscovery: Bool {
        self == .localDiscovery
    }

    var scale: GroupCardScale {
        presentationProfile.scale
    }

    var showsSubtitle: Bool {
        presentationProfile.showsSubtitle
    }

    var showsMetaLine: Bool {
        presentationProfile.showsMetaLine
    }

    var showsSectionTitles: Bool {
        presentationProfile.showsSectionTitles
    }

    var supportsCollapsedSkills: Bool {
        presentationProfile.supportsCollapsedSkills
    }

    var usesPlainPrimaryActionIcon: Bool {
        presentationProfile.usesPlainPrimaryActionIcon
    }

    var showsHeaderDivider: Bool {
        presentationProfile.showsHeaderDivider
    }

    var showsSummaryDivider: Bool {
        presentationProfile.showsSummaryDivider
    }

    var reservesMinimumHeight: Bool {
        presentationProfile.reservesMinimumHeight
    }

    var busyMessageStyle: BusyMessageStyle {
        presentationProfile.busyMessageStyle
    }

    var showsLoadingStatPlaceholders: Bool {
        presentationProfile.showsLoadingStatPlaceholders
    }
}

struct SharedGroupCard: View {
    enum BodySection: Hashable {
        case agents
        case skills
        case summary
    }

    enum SummaryKind: Hashable {
        case editableTags
        case readOnlyTags
        case recommendation
    }

    enum HeaderStatKind: Equatable {
        case downloads
        case star
        case github
        case localFile
    }

    struct EmbeddedSegmentFooterConfig: Equatable {
        struct SegmentOption: Equatable, Identifiable {
            let id: String
            let title: String
        }

        let selectedOptionId: String
        let options: [SegmentOption]
        let noticeText: String?
        let noticeHelpText: String?
        let noticeIsWarning: Bool
        let versionChoices: [LocalDiscoveryFooterConfig.VersionChoice]
        let selectedChoiceId: String?
        let statusText: String?
        let isConflict: Bool

        init(
            selectedOptionId: String,
            options: [SegmentOption],
            noticeText: String? = nil,
            noticeHelpText: String? = nil,
            noticeIsWarning: Bool = false,
            versionChoices: [LocalDiscoveryFooterConfig.VersionChoice] = [],
            selectedChoiceId: String? = nil,
            statusText: String? = nil,
            isConflict: Bool = false
        ) {
            self.selectedOptionId = selectedOptionId
            self.options = options
            self.noticeText = noticeText
            self.noticeHelpText = noticeHelpText
            self.noticeIsWarning = noticeIsWarning
            self.versionChoices = versionChoices
            self.selectedChoiceId = selectedChoiceId
            self.statusText = statusText
            self.isConflict = isConflict
        }
    }

    struct LocalDiscoveryFooterConfig: Equatable {
        struct VersionChoice: Equatable, Identifiable {
            let id: String
            let title: String
        }

        let isManaged: Bool
        let manageTitle: String
        let manageHelpText: String?
        let isManageDisabled: Bool
        let statusText: String?
        let isConflict: Bool
        let versionChoices: [VersionChoice]
        let selectedChoiceId: String?
        let showsLinkAction: Bool
        let showsIgnoreAction: Bool
    }

    struct StatusBadgeDetail: Equatable {
        enum Kind: Equatable {
            case security
            case diagnostic
        }

        struct FindingLine: Equatable, Identifiable {
            let id: String
            let kindLabel: String
            let location: String
        }

        let kind: Kind
        let findings: [FindingLine]
        let isPartialCoverage: Bool
    }

    private typealias RowItem = (
        id: String,
        label: String,
        shortLabel: String,
        isEnabled: Bool,
        selectionState: TargetSelectionTriState,
        sourceTitle: String?,
        highlightQuery: String?,
        privateNote: String?
    )

    @Environment(\.locale) private var locale
    @Environment(\.homeScrollInteractionGate) private var scrollGate
    let card: GroupCardModel
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let displayMode: GroupCardDisplayMode
    let clickPolicy: DesktopCardClickPolicy
    let skillsCollapsed: Bool
    let isUpdating: Bool
    let isQueued: Bool
    let onOpen: (() -> Void)?
    let onRename: (() -> Void)?
    let onUpdate: () -> Void
    let onTogglePinned: () -> Void
    let canDelete: Bool
    let onDelete: () -> Void
    let onToggleSkill: (String, Bool) -> Void
    let onToggleAllSkills: () -> Void
    let onToggleTarget: (String, Bool, Bool) -> Void
    let onToggleAllTargets: () -> Void
    let actionButtonTitle: String?
    let actionButtonHelpText: String?
    let actionButtonIcon: ActionIcon
    let isActionButtonDisabled: Bool
    let onActionButton: (() -> Void)?
    let secondaryHeaderActionTitle: String?
    let onSecondaryHeaderAction: (() -> Void)?
    let selectionChecked: Bool?
    let isSelectionDisabled: Bool
    let onToggleSelection: (() -> Void)?
    let onRelocateLocalFolder: (() -> Void)?
    let onUnpackCollection: (() -> Void)?
    let onEditVirtualGroupMembers: (() -> Void)?
    let onDissolveVirtualGroup: (() -> Void)?
    let onAddToVirtualGroup: (() -> Void)?
    let onUpgradeLegacyCollection: (() -> Void)?
    let isAgentsRowDisabled: Bool
    let embeddedSegmentFooter: EmbeddedSegmentFooterConfig?
    let onSelectEmbeddedSegment: ((String) -> Void)?
    let onRetryConfiguration: (() -> Void)?
    let groupTagItems: [GroupTagDisplayItem]
    let groupTagSuggestions: [GroupTagDisplayItem]
    let canCreateGroupTag: Bool
    let canDeleteGroupTags: Bool
    let onCreateGroupTag: ((String, DesktopAccentColor?) -> GroupTagMutationResult)?
    let onDeleteGroupTag: ((String) -> Void)?
    let onSelectGroupTag: ((GroupTagDisplayItem) -> Void)?
    let recommendationBadgeItems: [ImportViewModel.RecommendationBadgeItem]
    let recommendationDescription: String?
    let headerMetaHelpText: String?
    let localDiscoveryFooter: LocalDiscoveryFooterConfig?
    let statusBadgeDetail: StatusBadgeDetail?
    let onSelectLocalChoice: ((String) -> Void)?
    let onLocalLinkAction: (() -> Void)?
    let onLocalIgnoreAction: (() -> Void)?
    let onInspectStatusBadge: (() -> Void)?
    private let handlerPresenceMask: UInt32

    @State private var isActionMenuOpen = false
    @State private var isActionButtonHovered = false
    @State private var pinHoverToken = UUID()
    @State private var isEditingTags = false
    @State private var isDeletingTags = false
    @State private var actionMenuPlacement: GroupCardActionMenuPlacement = .below
    @State private var openOverflowSection: BodySection?

    private static let decimalNumberFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter
    }()

    private static let lightOnForegroundNSColor = NSColor(deviceRed: 38.0 / 255.0, green: 38.0 / 255.0, blue: 38.0 / 255.0, alpha: 1.0)
    private static let lightOffForegroundNSColor = NSColor(deviceRed: 38.0 / 255.0, green: 38.0 / 255.0, blue: 38.0 / 255.0, alpha: 0.78)
    private static let darkOnForegroundNSColor = NSColor(deviceRed: 239.0 / 255.0, green: 239.0 / 255.0, blue: 241.0 / 255.0, alpha: 1.0)
    private static let darkOffForegroundNSColor = NSColor(deviceRed: 239.0 / 255.0, green: 239.0 / 255.0, blue: 241.0 / 255.0, alpha: 0.78)

    private let actionMenuWidth: CGFloat = 176
    private let overflowPopoverWidth: CGFloat = 320
    private let overflowPopoverMaxHeight: CGFloat = 280

    init(
        card: GroupCardModel,
        theme: DesktopThemeMode,
        accent: DesktopAccentColor,
        displayMode: GroupCardDisplayMode,
        clickPolicy: DesktopCardClickPolicy,
        skillsCollapsed: Bool,
        isUpdating: Bool,
        isQueued: Bool = false,
        onOpen: (() -> Void)?,
        onRename: (() -> Void)? = nil,
        onUpdate: @escaping () -> Void,
        onTogglePinned: @escaping () -> Void,
        canDelete: Bool = true,
        onDelete: @escaping () -> Void,
        onToggleSkill: @escaping (String, Bool) -> Void,
        onToggleAllSkills: @escaping () -> Void,
        onToggleTarget: @escaping (String, Bool, Bool) -> Void,
        onToggleAllTargets: @escaping () -> Void,
        actionButtonTitle: String? = nil,
        actionButtonHelpText: String? = nil,
        actionButtonIcon: ActionIcon = .import,
        isActionButtonDisabled: Bool = false,
        onActionButton: (() -> Void)? = nil,
        secondaryHeaderActionTitle: String? = nil,
        onSecondaryHeaderAction: (() -> Void)? = nil,
        selectionChecked: Bool? = nil,
        isSelectionDisabled: Bool = false,
        onToggleSelection: (() -> Void)? = nil,
        onRelocateLocalFolder: (() -> Void)? = nil,
        onUnpackCollection: (() -> Void)? = nil,
        onEditVirtualGroupMembers: (() -> Void)? = nil,
        onDissolveVirtualGroup: (() -> Void)? = nil,
        onAddToVirtualGroup: (() -> Void)? = nil,
        onUpgradeLegacyCollection: (() -> Void)? = nil,
        isAgentsRowDisabled: Bool = false,
        embeddedSegmentFooter: EmbeddedSegmentFooterConfig? = nil,
        onSelectEmbeddedSegment: ((String) -> Void)? = nil,
        onRetryConfiguration: (() -> Void)? = nil,
        groupTagItems: [GroupTagDisplayItem] = [],
        groupTagSuggestions: [GroupTagDisplayItem] = [],
        canCreateGroupTag: Bool = false,
        canDeleteGroupTags: Bool = false,
        onCreateGroupTag: ((String, DesktopAccentColor?) -> GroupTagMutationResult)? = nil,
        onDeleteGroupTag: ((String) -> Void)? = nil,
        onSelectGroupTag: ((GroupTagDisplayItem) -> Void)? = nil,
        recommendationBadgeItems: [ImportViewModel.RecommendationBadgeItem] = [],
        recommendationDescription: String? = nil,
        headerMetaHelpText: String? = nil,
        localDiscoveryFooter: LocalDiscoveryFooterConfig? = nil,
        statusBadgeDetail: StatusBadgeDetail? = nil,
        onSelectLocalChoice: ((String) -> Void)? = nil,
        onLocalLinkAction: (() -> Void)? = nil,
        onLocalIgnoreAction: (() -> Void)? = nil,
        onInspectStatusBadge: (() -> Void)? = nil
    ) {
        self.card = card
        self.theme = theme
        self.accent = accent
        self.displayMode = displayMode
        self.clickPolicy = clickPolicy
        self.skillsCollapsed = skillsCollapsed
        self.isUpdating = isUpdating
        self.isQueued = isQueued
        self.onOpen = onOpen
        self.onRename = onRename
        self.onUpdate = onUpdate
        self.onTogglePinned = onTogglePinned
        self.canDelete = canDelete
        self.onDelete = onDelete
        self.onToggleSkill = onToggleSkill
        self.onToggleAllSkills = onToggleAllSkills
        self.onToggleTarget = onToggleTarget
        self.onToggleAllTargets = onToggleAllTargets
        self.actionButtonTitle = actionButtonTitle
        self.actionButtonHelpText = actionButtonHelpText
        self.actionButtonIcon = actionButtonIcon
        self.isActionButtonDisabled = isActionButtonDisabled
        self.onActionButton = onActionButton
        self.secondaryHeaderActionTitle = secondaryHeaderActionTitle
        self.onSecondaryHeaderAction = onSecondaryHeaderAction
        self.selectionChecked = selectionChecked
        self.isSelectionDisabled = isSelectionDisabled
        self.onToggleSelection = onToggleSelection
        self.onRelocateLocalFolder = onRelocateLocalFolder
        self.onUnpackCollection = onUnpackCollection
        self.onEditVirtualGroupMembers = onEditVirtualGroupMembers
        self.onDissolveVirtualGroup = onDissolveVirtualGroup
        self.onAddToVirtualGroup = onAddToVirtualGroup
        self.onUpgradeLegacyCollection = onUpgradeLegacyCollection
        self.isAgentsRowDisabled = isAgentsRowDisabled
        self.embeddedSegmentFooter = embeddedSegmentFooter
        self.onSelectEmbeddedSegment = onSelectEmbeddedSegment
        self.onRetryConfiguration = onRetryConfiguration
        self.groupTagItems = groupTagItems
        self.groupTagSuggestions = groupTagSuggestions
        self.canCreateGroupTag = canCreateGroupTag
        self.canDeleteGroupTags = canDeleteGroupTags
        self.onCreateGroupTag = onCreateGroupTag
        self.onDeleteGroupTag = onDeleteGroupTag
        self.onSelectGroupTag = onSelectGroupTag
        self.recommendationBadgeItems = recommendationBadgeItems
        self.recommendationDescription = recommendationDescription
        self.headerMetaHelpText = headerMetaHelpText
        self.localDiscoveryFooter = localDiscoveryFooter
        self.statusBadgeDetail = statusBadgeDetail
        self.onSelectLocalChoice = onSelectLocalChoice
        self.onLocalLinkAction = onLocalLinkAction
        self.onLocalIgnoreAction = onLocalIgnoreAction
        self.onInspectStatusBadge = onInspectStatusBadge
        var mask: UInt32 = 0
        if onOpen != nil { mask |= 1 << 0 }
        if onRename != nil { mask |= 1 << 1 }
        if onActionButton != nil { mask |= 1 << 2 }
        if onRetryConfiguration != nil { mask |= 1 << 3 }
        if onCreateGroupTag != nil { mask |= 1 << 4 }
        if onDeleteGroupTag != nil { mask |= 1 << 5 }
        if onSelectGroupTag != nil { mask |= 1 << 6 }
        if onInspectStatusBadge != nil { mask |= 1 << 7 }
        if onSecondaryHeaderAction != nil { mask |= 1 << 8 }
        if onRelocateLocalFolder != nil { mask |= 1 << 9 }
        if onUnpackCollection != nil { mask |= 1 << 10 }
        if onSelectEmbeddedSegment != nil { mask |= 1 << 11 }
        if onEditVirtualGroupMembers != nil { mask |= 1 << 12 }
        if onDissolveVirtualGroup != nil { mask |= 1 << 13 }
        if onAddToVirtualGroup != nil { mask |= 1 << 14 }
        if onUpgradeLegacyCollection != nil { mask |= 1 << 15 }
        self.handlerPresenceMask = mask
    }

    private var scale: GroupCardScale {
        displayMode.scale
    }

    private var isSaving: Bool {
        card.saveState.phase == .saving || card.saveState.phase == .pending
    }

    private var isOperationBusy: Bool {
        isUpdating || isQueued
    }

    private var isConfigurationReadOnly: Bool {
        card.saveState.phase == .readOnly
    }

    private var configurationNeedsRetry: Bool {
        card.saveState.phase == .failed || card.saveState.phase == .conflicted
    }

    private var isBusy: Bool {
        isOperationBusy
    }

    private var originalNameHelpText: String? {
        Self.originalNameHelpText(card: card, locale: locale)
    }

    private var busyContentOpacity: Double {
        guard isBusy else { return 1.0 }
        return displayMode.isLocalDiscovery ? 0.68 : 0.34
    }

    private var shouldShowPinnedIcon: Bool {
        card.isPinned && !isActionButtonHovered && !isActionMenuOpen
    }

    private var showsPrimaryActionButton: Bool {
        onActionButton != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: scale.cardSpacing) {
            header

            if card.isMissingAvailability, let onRelocateLocalFolder {
                missingFolderBanner(action: onRelocateLocalFolder)
            }

            if displayMode.showsHeaderDivider {
                dashedDivider
            }

            if !displayMode.isLocalDiscovery || !card.targets.isEmpty {
                agentsCardRow
                    .opacity(isAgentsRowDisabled ? 0.45 : 1.0)
                    .allowsHitTesting(!isAgentsRowDisabled)
                    .padding(.horizontal, -scale.cardInset)
            }

            if !displayMode.supportsCollapsedSkills || !skillsCollapsed {
                skillsCardRow
                    .padding(.horizontal, -scale.cardInset)
            }

            if showsSummary {
                if displayMode.showsSummaryDivider {
                    dashedDivider
                }
                summarySection
            }
            if let embeddedFooter = embeddedSegmentFooter {
                Spacer(minLength: 0)
                dashedDivider
                embeddedSegmentFooterSection(embeddedFooter)
            } else if displayMode.isLocalDiscovery {
                Spacer(minLength: 0)
                if let footer = localDiscoveryFooter {
                    dashedDivider
                    localDiscoveryFooterSection(footer)
                }
            }
        }
        .onChange(of: skillsCollapsed) { _, collapsed in
            if collapsed, openOverflowSection == .skills {
                openOverflowSection = nil
            }
        }
        .onChange(of: canDeleteGroupTags) { _, canDelete in
            if !canDelete, isDeletingTags {
                isDeletingTags = false
            }
        }
        .onChange(of: groupTagItems.isEmpty) { _, isEmpty in
            if isEmpty, isDeletingTags {
                isDeletingTags = false
            }
        }
        .opacity(busyContentOpacity)
        .modifier(ConditionalBlurModifier(isBlurred: isBusy && !displayMode.isLocalDiscovery, radius: 0.8))
        .padding(scale.cardInset)
        .frame(
            minHeight: minimumHeight,
            maxHeight: displayMode.isLocalDiscovery ? .infinity : nil,
            alignment: .topLeading
        )
        .background {
            RoundedRectangle(cornerRadius: scale.cornerRadius)
                .fill(AppTheme.groupCardFill(for: theme))
                .shadow(
                    color: AppTheme.cardElevationShadow(for: theme),
                    radius: theme == .dark ? 4 : 3,
                    x: 0,
                    y: 1
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: scale.cornerRadius)
                .stroke(
                    selectionChecked == true
                        ? AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.65 : 0.55)
                        : AppTheme.cardStroke(for: theme),
                    lineWidth: selectionChecked == true ? 1.25 : 0.85
                )
        }
        .modifier(ConditionalSkillsCollapseAnimation(enabled: displayMode.supportsCollapsedSkills, value: skillsCollapsed))
        .desktopMotionCard(
            theme: theme,
            accent: accent,
            isEnabled: clickPolicy.allowsWholeCardTap && onOpen != nil && !isBusy
        )
        .contentShape(RoundedRectangle(cornerRadius: scale.cornerRadius))
        .modifier(
            CardOpenGestureModifier(
                isEnabled: clickPolicy.allowsWholeCardTap && onOpen != nil,
                isBusy: isBusy,
                onOpen: onOpen
            )
        )
        .background {
            if isEditingTags || isDeletingTags {
                GroupTagEditorNotificationObserver(
                    sourceId: card.id,
                    onDismiss: {
                        isEditingTags = false
                        isDeletingTags = false
                    }
                )
            }
        }
        .overlay {
            if isBusy && displayMode.busyMessageStyle != .downloading {
                RoundedRectangle(cornerRadius: scale.cornerRadius)
                    .fill(Self.busyOverlayScrimColor(for: theme))
                    .overlay {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                                .tint(AppTheme.textPrimary(for: theme))
                            Text(loadingMessage)
                                .font(.system(size: scale.metaSize, weight: .semibold))
                        }
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Self.busyOverlayBadgeBackground(for: theme))
                        .clipShape(Capsule())
                        .shadow(
                            color: Self.busyOverlayBadgeShadowColor(for: theme),
                            radius: 12,
                            x: 0,
                            y: 6
                        )
                    }
                    .allowsHitTesting(false)
            } else if isSaving && displayMode.busyMessageStyle != .downloading {
                VStack {
                    Spacer(minLength: 0)
                    HStack {
                        Spacer(minLength: 0)
                        HStack(spacing: 5) {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(AppTheme.textPrimary(for: theme))
                            Text(loadingMessage)
                                .font(.system(size: max(10, scale.metaSize - 1), weight: .semibold))
                        }
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Self.busyOverlayBadgeBackground(for: theme))
                        .clipShape(Capsule())
                        .overlay {
                            Capsule()
                                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                        }
                        .shadow(
                            color: Self.busyOverlayBadgeShadowColor(for: theme),
                            radius: 6,
                            x: 0,
                            y: 2
                        )
                    }
                }
                .padding(8)
                .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private var header: some View {
        VStack(alignment: .leading, spacing: scale.headerSpacing) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: scale.headerSpacing) {
                    if let onOpen {
                        Button {
                            onOpen()
                        } label: {
                            headerPrimaryButtonLabel
                        }
                        .buttonStyle(.plain)
                        .disabled(isBusy)
                    } else {
                        headerPrimaryContent
                    }
                    if Self.reservesHeaderStatsRow(card: card, displayMode: displayMode) {
                        headerStatsRow
                            .contentShape(Rectangle())
                            .onTapGesture {
                                guard onOpen != nil, !isBusy else { return }
                                onOpen?()
                            }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
                headerAction
            }
            if Self.reservesGroupNoteSlot(displayMode: displayMode) {
                groupNoteHeaderRow
            }
        }
        .padding(.bottom, scale.headerBottomSpacing)
    }

    @ViewBuilder
    private var groupNoteHeaderRow: some View {
        if let note = groupNoteText {
            let condensed = Self.condensedNoteText(note)
            let labelView = HStack(spacing: 5) {
                Image(systemName: "note.text")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(AppTheme.textMuted(for: theme).opacity(0.75))
                Text(condensed)
                    .font(.system(size: max(11, scale.metaSize - 0.5), weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(
                maxWidth: .infinity,
                minHeight: Self.groupNoteSlotHeight,
                maxHeight: Self.groupNoteSlotHeight,
                alignment: .leading
            )
            .contentShape(Rectangle())
            .help(note)

            if let onOpen {
                Button {
                    onOpen()
                } label: {
                    labelView
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
            } else {
                labelView
            }
        } else {
            Color.clear
                .frame(
                    maxWidth: .infinity,
                    minHeight: Self.groupNoteSlotHeight,
                    maxHeight: Self.groupNoteSlotHeight
                )
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var headerAction: some View {
        if configurationNeedsRetry, let onRetryConfiguration {
            retryConfigurationButton(action: onRetryConfiguration)
        } else if let selectionChecked, let onToggleSelection {
            if isBusy {
                importActionContent(
                    foreground: AppTheme.brand(for: accent, in: theme)
                )
                .frame(width: 28, height: 28)
                .background(
                    AppTheme.brand(for: accent, in: theme)
                        .opacity(theme == .dark ? 0.24 : 0.16)
                )
                .clipShape(RoundedRectangle(cornerRadius: scale.cornerRadius - 2))
            } else {
                Button(action: onToggleSelection) {
                    Image(systemName: selectionChecked ? "checkmark.square.fill" : "square")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(
                            selectionChecked
                                ? AppTheme.brand(for: accent, in: theme)
                                : AppTheme.textMuted(for: theme).opacity(isSelectionDisabled ? 0.35 : 0.85)
                        )
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isSelectionDisabled)
                .accessibilityLabel(actionButtonHelpText ?? "")
            }
        } else if showsPrimaryActionButton {
            HStack(spacing: 6) {
                if let secondaryTitle = secondaryHeaderActionTitle,
                   let onSecondaryHeaderAction,
                   !isBusy {
                    Button(action: onSecondaryHeaderAction) {
                        Text(secondaryTitle)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                            .padding(.horizontal, 6)
                            .frame(height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                importButton
            }
        } else if displayMode.isLocalDiscovery {
            EmptyView()
        } else {
            pinButton
        }
    }

    private func missingFolderBanner(action: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "folder.badge.questionmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AppTheme.statusWarning(for: theme))
            Text(t("group_card.status.folder_missing"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .lineLimit(1)
            Spacer(minLength: 4)
            Button(action: action) {
                Text(t("group_card.action.locate_folder"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.18 : 0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .disabled(isBusy)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(AppTheme.statusWarning(for: theme).opacity(theme == .dark ? 0.12 : 0.08))
        .clipShape(RoundedRectangle(cornerRadius: 7))
    }

    private var liveSourcePill: some View {
        Text("LIVE")
            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(AppTheme.brand(for: accent, in: theme))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.18 : 0.12))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay {
                RoundedRectangle(cornerRadius: 4)
                    .stroke(AppTheme.brand(for: accent, in: theme).opacity(0.30), lineWidth: 0.5)
            }
            .fixedSize()
    }

    private var virtualGroupPill: some View {
        Text(t("virtual_group.badge"))
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(AppTheme.brand(for: accent, in: theme))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.18 : 0.12))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay {
                RoundedRectangle(cornerRadius: 4)
                    .stroke(AppTheme.brand(for: accent, in: theme).opacity(0.30), lineWidth: 0.5)
            }
            .fixedSize()
    }

    private var legacyFrozenCollectionPill: some View {
        Text(t("virtual_group.legacy.badge"))
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(AppTheme.statusWarning(for: theme))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(AppTheme.statusWarning(for: theme).opacity(theme == .dark ? 0.18 : 0.12))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay {
                RoundedRectangle(cornerRadius: 4)
                    .stroke(AppTheme.statusWarning(for: theme).opacity(0.30), lineWidth: 0.5)
            }
            .fixedSize()
    }

    private func retryConfigurationButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(t("import.action.retry_prepare"), systemImage: "arrow.clockwise")
                .font(.system(size: scale.metaSize, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(AppTheme.documentBlock(for: theme))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t("import.action.retry_prepare"))
    }

    private var headerPrimaryContent: some View {
        VStack(alignment: .leading, spacing: max(2, scale.headerSpacing)) {
            HStack(alignment: .center, spacing: 6) {
                Text(card.title)
                    .font(.system(size: scale.titleSize, weight: .regular))
                    .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if card.showsRecentlyUpdatedIndicator {
                    Circle()
                        .fill(AppTheme.statusSuccess(for: theme))
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                }
                if card.errorCount > 0 {
                    GroupCardStatusBadge(
                        kind: .error,
                        count: card.errorCount,
                        detail: statusBadgeDetail,
                        theme: theme,
                        accent: accent,
                        locale: locale,
                        usesButtonAction: onOpen == nil && onInspectStatusBadge != nil,
                        canTapToInspect: onInspectStatusBadge != nil || onOpen != nil,
                        onInspect: onInspectStatusBadge ?? onOpen
                    )
                }
                if card.warningCount > 0 {
                    let badgeKind: GroupCardStatusBadge.BadgeKind = (
                        statusBadgeDetail?.kind == .security
                            || displayMode.isLocalDiscovery
                            || displayMode == .importSearch
                            || displayMode == .importRecommendation
                    ) ? .securityWarning : .diagnosticWarning
                    GroupCardStatusBadge(
                        kind: badgeKind,
                        count: card.warningCount,
                        detail: statusBadgeDetail,
                        theme: theme,
                        accent: accent,
                        locale: locale,
                        usesButtonAction: onOpen == nil && onInspectStatusBadge != nil,
                        canTapToInspect: onInspectStatusBadge != nil || onOpen != nil,
                        onInspect: onInspectStatusBadge ?? onOpen
                    )
                }
                if let updateStatus = card.updateStatus {
                    Text(t("group.update.status.\(updateStatus)"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(updateStatusColor(updateStatus))
                        .lineLimit(1)
                }
                if Self.showsOriginalNameIndicator(title: card.title, originalDisplayName: card.originalDisplayName) {
                    OriginalNameInfoIcon(text: originalNameHelpText ?? "", theme: theme)
                }
            }
            if displayMode.showsSubtitle {
                if let byline = card.byline {
                    Text(byline)
                        .font(.system(size: scale.metaSize, weight: .regular))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(
                            minHeight: displayMode.isLocalDiscovery ? 30 : nil,
                            alignment: .topLeading
                        )
                } else if displayMode.isLocalDiscovery {
                    Color.clear
                        .frame(height: 30)
                }
            }
        }
    }

    private func updateStatusColor(_ status: String) -> Color {
        switch status {
        case "changed-here", "upstream-removed", "check-failed":
            return AppTheme.statusWarning(for: theme)
        case "update-available", "skill-added":
            return AppTheme.brand(for: accent, in: theme)
        default:
            return AppTheme.statusSuccess(for: theme)
        }
    }

    private var headerPrimaryButtonLabel: some View {
        headerPrimaryContent
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
    }

    @ViewBuilder
    private var headerStatsRow: some View {
        if let headerMetaLine = card.headerMetaLine, !headerMetaLine.isEmpty {
            if displayMode.isLocalDiscovery, let localPath = card.groupPath ?? card.stats.localPath {
                Button {
                    openPath(localPath)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder")
                            .font(.system(size: 10, weight: .medium))
                        Text(headerMetaLine)
                            .font(.system(size: max(10, scale.metaSize - 1), design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: scale.metaSize + 4, alignment: .leading)
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                }
                .buttonStyle(.plain)
                .help(headerMetaHelpText ?? localPath)
            } else {
                Text(headerMetaLine)
                    .font(.system(size: scale.metaSize, weight: .regular))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: scale.metaSize + 4, alignment: .leading)
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .lineLimit(1)
            }
        } else {
            HStack(spacing: 10) {
                if card.isVirtualGroup {
                    virtualGroupPill
                } else if card.isLegacyFrozenCollection {
                    legacyFrozenCollectionPill
                } else if card.isLiveLocalSource {
                    liveSourcePill
                }
                if card.movedOutLeafCount > 0 {
                    Text(t("virtual_group.card.moved_out_hint", card.movedOutLeafCount))
                        .font(.system(size: max(10, scale.metaSize - 1), weight: .regular))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                if let downloadCount = card.stats.downloadCount {
                    statItem(icon: .downloads, text: countText(downloadCount))
                } else if showsLoadingStatPlaceholders {
                    statPlaceholder(width: 42)
                }
                if let starCount = card.stats.starCount {
                    statItem(icon: .star, text: countText(starCount))
                } else if showsLoadingStatPlaceholders {
                    statPlaceholder(width: 38)
                }
                if let githubURL = card.stats.githubURL {
                    Button {
                        if let url = URL(string: githubURL) {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        statIcon(.github)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(githubURL)
                    .accessibilityLabel("GitHub")
                } else if showsLoadingStatPlaceholders {
                    statPlaceholder(width: 16)
                }
                if let groupPath = card.groupPath ?? card.stats.localPath {
                    Button {
                        openPath(groupPath)
                    } label: {
                        statIcon(.localFile)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(groupPath)
                    .accessibilityLabel(groupPath)
                } else if showsLoadingStatPlaceholders {
                    statPlaceholder(width: 16)
                }
                Spacer(minLength: 0)
            }
            .frame(height: scale.metaSize + 4, alignment: .leading)
            .foregroundStyle(AppTheme.textMuted(for: theme))
            .lineLimit(1)
        }
    }

    private var pinButton: some View {
        Button {
            actionMenuPlacement = resolvedActionMenuPlacementFromMouse()
            isActionMenuOpen.toggle()
        } label: {
            actionIcon(shouldShowPinnedIcon ? .pin : .more, size: 12)
                .foregroundStyle(shouldShowPinnedIcon ? AppTheme.brand(for: accent, in: theme) : AppTheme.textMuted(for: theme))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .desktopGridCompactButton(isEnabled: !isBusy && !isConfigurationReadOnly)
        .disabled(isBusy || isConfigurationReadOnly)
        .accessibilityLabel(card.isPinned ? t("group_card.action.unpin") : t("group_card.action.pin"))
        .modifier(
            ConditionalHoverModifier(isEnabled: card.isPinned) { isHovering in
                if isHovering {
                    if scrollGate.isScrolling {
                        let token = pinHoverToken
                        scrollGate.registerPendingHoverResume(token: token) {
                            if !isActionButtonHovered {
                                isActionButtonHovered = true
                            }
                        }
                        return
                    }
                    scrollGate.clearPendingHoverResume(token: pinHoverToken)
                    if !isActionButtonHovered {
                        isActionButtonHovered = true
                    }
                } else {
                    scrollGate.clearPendingHoverResume(token: pinHoverToken)
                    if isActionButtonHovered {
                        isActionButtonHovered = false
                    }
                }
            }
        )
        .onDisappear {
            scrollGate.clearPendingHoverResume(token: pinHoverToken)
        }
            .popover(
                isPresented: $isActionMenuOpen,
                attachmentAnchor: actionMenuPlacement.attachmentAnchor,
                arrowEdge: actionMenuPlacement.arrowEdge
            ) {
            VStack(alignment: .leading, spacing: 4) {
                if let onUpgradeLegacyCollection {
                    actionMenuButton(
                        title: t("virtual_group.action.upgrade_legacy"),
                        icon: .groupEditor,
                        foreground: AppTheme.statusWarning(for: theme)
                    ) {
                        isActionMenuOpen = false
                        onUpgradeLegacyCollection()
                    }
                }
                actionMenuButton(
                    title: card.isPinned ? t("group_card.action.unpin") : t("group_card.action.pin"),
                    icon: .pin,
                    foreground: card.isPinned ? AppTheme.brand(for: accent, in: theme) : AppTheme.textMuted(for: theme)
                ) {
                    isActionMenuOpen = false
                    onTogglePinned()
                }
                if let onRename {
                    actionMenuButton(
                        title: t("group_card.action.rename"),
                        icon: .rename,
                        foreground: AppTheme.textMuted(for: theme)
                    ) {
                        isActionMenuOpen = false
                        onRename()
                    }
                }
                if let onEditVirtualGroupMembers {
                    actionMenuButton(
                        title: t("virtual_group.action.edit_members"),
                        icon: .groupEditor,
                        foreground: AppTheme.textMuted(for: theme)
                    ) {
                        isActionMenuOpen = false
                        onEditVirtualGroupMembers()
                    }
                }
                if let onAddToVirtualGroup {
                    actionMenuButton(
                        title: t("virtual_group.action.add_to_group"),
                        icon: .groupEditor,
                        foreground: AppTheme.textMuted(for: theme)
                    ) {
                        isActionMenuOpen = false
                        onAddToVirtualGroup()
                    }
                }
                actionMenuButton(
                    title: card.isVirtualGroup
                        ? t("virtual_group.action.update_linked_sources")
                        : t("group_card.action.update"),
                    icon: .update,
                    foreground: AppTheme.textMuted(for: theme)
                ) {
                    isActionMenuOpen = false
                    onUpdate()
                }
                if onCreateGroupTag != nil {
                    actionMenuButton(
                        title: isEditingTags ? t("group_card.action.cancel_edit_tags") : t("group_card.action.edit_tags"),
                        icon: isEditingTags ? .close : .tagAdd,
                        foreground: AppTheme.textMuted(for: theme)
                    ) {
                        isActionMenuOpen = false
                        isDeletingTags = false
                        setTagEditing(!isEditingTags)
                    }
                }
                if canDeleteGroupTags {
                    actionMenuButton(
                        title: isDeletingTags ? t("group_card.action.done_delete_tags") : t("group_card.action.delete_tags"),
                        icon: isDeletingTags ? .close : .tagDelete,
                        foreground: AppTheme.textMuted(for: theme)
                    ) {
                        isActionMenuOpen = false
                        isEditingTags = false
                        isDeletingTags.toggle()
                    }
                }
                if let onUnpackCollection {
                    actionMenuButton(
                        title: t("group_card.action.unpack_collection"),
                        icon: .groupEditor,
                        foreground: AppTheme.textMuted(for: theme)
                    ) {
                        isActionMenuOpen = false
                        onUnpackCollection()
                    }
                }
                if let onDissolveVirtualGroup {
                    actionMenuButton(
                        title: t("virtual_group.action.dissolve_ellipsis"),
                        icon: .close,
                        foreground: AppTheme.statusError(for: theme)
                    ) {
                        isActionMenuOpen = false
                        onDissolveVirtualGroup()
                    }
                }
                if canDelete {
                    actionMenuButton(
                        title: t("group_card.action.delete"),
                        icon: .delete,
                        foreground: AppTheme.statusError(for: theme)
                    ) {
                        isActionMenuOpen = false
                        onDelete()
                    }
                }
            }
            .padding(6)
            .background(AppTheme.pageBackground(for: theme))
            .frame(width: actionMenuWidth)
        }
    }

    private var importButton: some View {
        let isDisabled = isBusy || isActionButtonDisabled
        let buttonTitle = actionButtonTitle ?? t("group_card.action.import")
        let statusColor = actionButtonStatusColor
        let keepsStatusColorWhenDisabled = actionButtonIcon == .checkmark
        let primaryForeground = isDisabled
            && !keepsStatusColorWhenDisabled
            ? AppTheme.textMuted(for: theme)
            : statusColor ?? AppTheme.brand(for: accent, in: theme)
        let primaryBackground = isDisabled
            && !keepsStatusColorWhenDisabled
            ? AppTheme.surface(for: theme)
            : (statusColor ?? AppTheme.brand(for: accent, in: theme)).opacity(theme == .dark ? 0.38 : 0.30)
        let filledForeground = isDisabled
            ? AppTheme.textMuted(for: theme)
            : AppTheme.pageBackground(for: theme)
        let filledBackground = isDisabled
            ? AppTheme.surface(for: theme)
            : AppTheme.brand(for: accent, in: theme)

        let usesSquareIconStyle = displayMode.usesPlainPrimaryActionIcon
            || (displayMode.isLocalDiscovery && (actionButtonTitle == nil || actionButtonIcon == .checkmark || actionButtonIcon == .failure))

        return Button {
            onActionButton?()
        } label: {
            if usesSquareIconStyle {
                importActionContent(foreground: primaryForeground)
                    .frame(width: 28, height: 28)
                    .background(primaryBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: scale.cornerRadius - 2)
                            .stroke(AppTheme.border(for: theme), lineWidth: (isDisabled && !keepsStatusColorWhenDisabled) ? 1 : 0)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: scale.cornerRadius - 2))
                    .contentShape(Rectangle())
            } else {
                let usesStatusBadgeStyle = keepsStatusColorWhenDisabled && isDisabled && !isBusy
                let pillForeground: Color = usesStatusBadgeStyle
                    ? (statusColor ?? AppTheme.statusSuccess(for: theme))
                    : filledForeground
                let pillBackground: Color = usesStatusBadgeStyle
                    ? (statusColor ?? AppTheme.statusSuccess(for: theme)).opacity(theme == .dark ? 0.22 : 0.14)
                    : filledBackground

                HStack(spacing: 5) {
                    if isBusy {
                        importActionContent(foreground: pillForeground)
                    } else if usesStatusBadgeStyle {
                        actionIcon(actionButtonIcon, size: 11)
                            .foregroundStyle(pillForeground)
                    } else if !displayMode.isLocalDiscovery {
                        actionIcon(actionButtonIcon, size: 11)
                            .foregroundStyle(pillForeground)
                    }

                    Text(buttonTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(pillForeground)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(pillBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: scale.cornerRadius - 2)
                        .stroke(
                            AppTheme.border(for: theme),
                            lineWidth: (isDisabled && !usesStatusBadgeStyle) ? 1 : 0
                        )
                )
                .clipShape(RoundedRectangle(cornerRadius: scale.cornerRadius - 2))
            }
        }
        .buttonStyle(.plain)
        .desktopMotionButton(
            kind: usesSquareIconStyle ? .icon : .primary,
            theme: theme,
            accent: accent,
            isEnabled: !isDisabled
        )
        .help(actionButtonHelpText ?? buttonTitle)
    }

    @ViewBuilder
    private func importActionContent(foreground: Color) -> some View {
        if isBusy {
            if isQueued {
                actionIcon(.queued, size: 12)
                    .foregroundStyle(foreground)
            } else {
                actionIcon(.loading, size: 12)
                    .foregroundStyle(foreground)
                    .rotationEffect(.degrees(isBusy ? 360 : 0))
                    .animation(
                        .linear(duration: 1).repeatForever(autoreverses: false),
                        value: isBusy
                    )
            }
        } else {
            actionIcon(actionButtonIcon, size: 12)
                .foregroundStyle(foreground)
                .transition(.scale.combined(with: .opacity))
        }
    }

    private var actionButtonStatusColor: Color? {
        switch actionButtonIcon {
        case .checkmark:
            return AppTheme.statusSuccess(for: theme)
        case .timeout:
            return AppTheme.statusWarning(for: theme)
        case .failure:
            return AppTheme.statusError(for: theme)
        default:
            return nil
        }
    }

    private var loadingMessage: String {
        if isSaving {
            return t("common.status.applying")
        }
        if isQueued && !isUpdating {
            return t("group_card.loading.queued")
        }
        if displayMode.busyMessageStyle == .downloading {
            return t("group_card.loading.downloading")
        }
        return t("group_card.loading.updating")
    }

    private var summaryKind: SummaryKind? {
        Self.resolvedSummaryKind(
            hasEditableTags: onCreateGroupTag != nil,
            hasReadOnlyTags: !groupTagItems.isEmpty,
            hasRecommendationSummary: hasRecommendationSummary
        )
    }

    private var groupNoteText: String? {
        guard Self.reservesGroupNoteSlot(displayMode: displayMode) else {
            return nil
        }
        let trimmed = card.privateNote?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private var showsSummary: Bool {
        summaryKind != nil
    }

    private var hasRecommendationSummary: Bool {
        !recommendationBadgeItems.isEmpty
            || ((recommendationDescription?.isEmpty) == false)
    }

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch summaryKind {
            case .editableTags:
                GroupCardTagSummaryView(
                    theme: theme,
                    accent: accent,
                    controlHeight: scale.triStateHeight,
                    cornerRadius: scale.cornerRadius - 2,
                    tagItems: groupTagItems,
                    suggestions: groupTagSuggestions,
                    canAddMore: canCreateGroupTag,
                    isEditing: isEditingTags,
                    isDeleteMode: isDeletingTags,
                    onEditingChange: { isEditing in
                        setTagEditing(isEditing)
                    },
                    onCreate: onCreateGroupTag,
                    onDelete: { item in
                        onDeleteGroupTag?(item.id)
                    },
                    onSelect: onSelectGroupTag
                )
            case .readOnlyTags:
                readOnlyTagRow
            case .recommendation:
                recommendationSummary
            case .none:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var readOnlyTagRow: some View {
        HStack(spacing: GroupCardTagMetrics.rowSpacing) {
            ForEach(groupTagItems) { item in
                Text("#\(item.title)")
                    .font(.system(size: GroupCardTagMetrics.fontSize, weight: .regular))
                    .foregroundStyle(AppTheme.brand(for: item.accent, in: theme))
                    .lineLimit(1)
                    .padding(.horizontal, GroupCardTagMetrics.horizontalPadding)
                    .padding(.vertical, GroupCardTagMetrics.verticalPadding)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }

    private var recommendationSummary: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !recommendationBadgeItems.isEmpty {
                recommendationBadgeRow
            }

            if let recommendationDescription, !recommendationDescription.isEmpty {
                Text(recommendationDescription)
                    .font(.system(size: scale.metaSize, weight: .regular))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var recommendationBadgeRow: some View {
        HStack(spacing: GroupCardTagMetrics.rowSpacing) {
            ForEach(recommendationBadgeItems) { badge in
                let badgeAccent = Self.recommendationBadgeAccent(tagId: badge.id)
                Text("#\(badge.title)")
                    .font(.system(size: GroupCardTagMetrics.fontSize, weight: .regular))
                    .foregroundStyle(AppTheme.brand(for: badgeAccent, in: theme))
                    .lineLimit(1)
                    .padding(.horizontal, GroupCardTagMetrics.horizontalPadding)
                    .padding(.vertical, GroupCardTagMetrics.verticalPadding)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }

    @ViewBuilder
    private func embeddedSegmentFooterSection(_ footer: EmbeddedSegmentFooterConfig) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let statusText = footer.statusText, !statusText.isEmpty {
                Text(statusText)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(
                        footer.isConflict
                            ? AppTheme.statusWarning(for: theme)
                            : AppTheme.textMuted(for: theme)
                    )
                    .fixedSize(horizontal: false, vertical: true)
            }

            if footer.versionChoices.count > 1 {
                SkillFlowSegmentedControl(
                    selection: Binding(
                        get: { footer.selectedChoiceId ?? footer.versionChoices.first?.id ?? "local" },
                        set: { onSelectLocalChoice?($0) }
                    ),
                    options: footer.versionChoices.map { .init(value: $0.id, title: $0.title) },
                    theme: theme,
                    accent: accent,
                    size: .compact
                )
            }

            if !footer.options.isEmpty {
                SkillFlowSegmentedControl(
                    selection: Binding(
                        get: { footer.selectedOptionId },
                        set: { onSelectEmbeddedSegment?($0) }
                    ),
                    options: footer.options.map { .init(value: $0.id, title: $0.title) },
                    theme: theme,
                    accent: accent,
                    size: .compact
                )
            }

            if let noticeText = footer.noticeText, !noticeText.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: footer.noticeIsWarning ? "exclamationmark.triangle" : "info.circle")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(
                            footer.noticeIsWarning
                                ? AppTheme.statusWarning(for: theme)
                                : AppTheme.textMuted(for: theme)
                        )
                    Text(noticeText)
                        .font(.system(size: 10, weight: .regular))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .help(footer.noticeHelpText ?? noticeText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func localDiscoveryFooterSection(_ footer: LocalDiscoveryFooterConfig) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if footer.statusText != nil || footer.versionChoices.count > 1 {
                VStack(alignment: .leading, spacing: 6) {
                    if let statusText = footer.statusText, !statusText.isEmpty {
                        Text(statusText)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(
                                footer.isConflict
                                    ? AppTheme.statusWarning(for: theme)
                                    : AppTheme.textMuted(for: theme)
                            )
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if footer.versionChoices.count > 1 {
                        SkillFlowSegmentedControl(
                            selection: Binding(
                                get: { footer.selectedChoiceId ?? footer.versionChoices.first?.id ?? "local" },
                                set: { onSelectLocalChoice?($0) }
                            ),
                            options: footer.versionChoices.map { .init(value: $0.id, title: $0.title) },
                            theme: theme,
                            accent: accent,
                            size: .compact
                        )
                    }
                }
            }

            HStack(spacing: 6) {
                if footer.isManaged {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.statusSuccess(for: theme))
                    Text(footer.manageTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.statusSuccess(for: theme))
                    Spacer(minLength: 0)
                } else if isBusy {
                    ProgressView()
                        .controlSize(.small)
                    Text(t("common.status.applying"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                    Spacer(minLength: 0)
                } else {
                    Button {
                        onActionButton?()
                    } label: {
                        Text(footer.manageTitle)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(
                                footer.isManageDisabled
                                    ? AppTheme.textMuted(for: theme)
                                    : AppTheme.pageBackground(for: theme)
                            )
                            .padding(.horizontal, 11)
                            .frame(height: 28)
                            .background(
                                footer.isManageDisabled
                                    ? AppTheme.documentBlock(for: theme)
                                    : AppTheme.brand(for: accent, in: theme)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .disabled(footer.isManageDisabled)
                    .help(footer.manageHelpText ?? footer.manageTitle)

                    if footer.showsLinkAction {
                        Button {
                            onLocalLinkAction?()
                        } label: {
                            Text(t("import.local.discovery.action.link"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(AppTheme.textPrimary(for: theme))
                                .padding(.horizontal, 10)
                                .frame(height: 28)
                                .background(AppTheme.documentBlock(for: theme))
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 7)
                                        .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                                }
                        }
                        .buttonStyle(.plain)
                        .help(t("import.local.discovery.link_help"))
                    }

                    Spacer(minLength: 0)

                    if footer.showsIgnoreAction {
                        Button {
                            onLocalIgnoreAction?()
                        } label: {
                            Text(t("home.external_takeover.ignore"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(AppTheme.textMuted(for: theme))
                                .padding(.horizontal, 6)
                                .frame(height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(t("import.local.discovery.ignore_help"))
                    }
                }
            }
            .frame(height: 28)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var agentsCardRow: some View {
        let resolvedTitle = t("common.section.agents")
        let handLeadingGap: CGFloat = scale == .menu ? 6 : 8

        return GroupCardAgentHandRow(
            targets: card.targets,
            isLoading: card.targetsLoading,
            isReadOnly: isAgentsRowDisabled,
            showsSectionTitles: displayMode.showsSectionTitles,
            scale: scale,
            handLeadingGap: handLeadingGap,
            fill: AppTheme.groupCardFill(for: theme),
            isBusy: isBusy,
            header: { isOverflowing in
                sectionHeader(
                    section: .agents,
                    title: resolvedTitle,
                    selection: card.targetSelection,
                    itemsProvider: {
                        card.targets.map { ($0.id, $0.label, $0.shortLabel, $0.isEnabled, $0.selectionState, nil, nil, nil) }
                    },
                    compact: true,
                    loading: card.targetsLoading,
                    isReadOnly: isAgentsRowDisabled,
                    isOverflowing: isOverflowing,
                    onToggleAll: onToggleAllTargets,
                    action: onToggleTarget
                )
            },
            leadingControl: {
                if !isAgentsRowDisabled {
                    triStateSwitch(card.targetSelection, loading: false, action: onToggleAllTargets)
                }
            },
            loadingContent: {
                HStack(spacing: scale.rowSpacing) {
                    ForEach(0..<3, id: \.self) { _ in
                        loadingPill
                    }
                }
            },
            chipContent: { target, presentation in
                inlineTargetChip(target, isReadOnly: isAgentsRowDisabled, presentation: presentation)
            }
        )
    }

    private var skillsCardRow: some View {
        let resolvedTitle = sectionTitleText(baseTitle: t("group_card.section.skills"), compact: false)
        let rowFit = skillRowOverflowAndVisibleCount(
            skills: card.skills,
            loading: card.skillsLoading,
            isReadOnly: false
        )
        let prefixSkills = rowFit.visibleCount < card.skills.count
            ? Array(card.skills.prefix(rowFit.visibleCount))
            : card.skills

        return GroupCardOverflowRow(
            showsSectionTitles: displayMode.showsSectionTitles,
            estimatedOverflow: rowFit.isOverflowing,
            totalItemCount: card.skills.count,
            initialVisibleCount: prefixSkills.count,
            rowSpacing: scale.rowSpacing,
            height: scale.chipHeight,
            fadeWidth: scale.fadeWidth,
            fill: AppTheme.groupCardFill(for: theme),
            contentPadding: scale.cardInset,
            isBusy: isBusy,
            enablesHorizontalWheelScroll: !card.skillsLoading,
            header: { isOverflowing in
                sectionHeader(
                    section: .skills,
                    title: resolvedTitle,
                    selection: card.skillSelection,
                    itemsProvider: {
                        card.skills.map { ($0.id, $0.label, $0.label, $0.isEnabled, $0.isEnabled ? .all : .none, $0.sourceTitle, $0.highlightQuery, $0.privateNote) }
                    },
                    compact: false,
                    loading: card.skillsLoading,
                    isReadOnly: false,
                    isOverflowing: isOverflowing,
                    onToggleAll: onToggleAllSkills,
                    action: { id, enabled, _ in
                        onToggleSkill(id, enabled)
                    }
                )
            },
            content: { extraVisibleCount in
                let targetCount = min(card.skills.count, prefixSkills.count + extraVisibleCount)
                let renderedSkills = targetCount < card.skills.count
                    ? Array(card.skills.prefix(targetCount))
                    : card.skills
                HStack(spacing: scale.rowSpacing) {
                    triStateSwitch(card.skillSelection, loading: false, action: onToggleAllSkills)
                    if card.skillsLoading {
                        ForEach(0..<3, id: \.self) { _ in
                            loadingPill
                        }
                    } else {
                        ForEach(renderedSkills) { skill in
                            inlineSkillChip(skill)
                        }
                    }
                }
            }
        )
    }

    @ViewBuilder
    private func inlineTargetChip(
        _ target: GroupCardTarget,
        isReadOnly: Bool,
        presentation: TargetChipPresentation = .standalone
    ) -> some View {
        let helpText = target.selectionState == .partial
            ? t("virtual_group.agent.partial_tooltip", target.label)
            : target.label
        let view = targetToggle(
            targetId: target.id,
            fallbackText: target.shortLabel,
            accessibilityLabel: target.label,
            selectionState: target.selectionState,
            presentation: presentation
        )
        if isReadOnly {
            view
                .accessibilityLabel(target.label)
                .help(helpText)
        } else {
            Button {
                let nextEnabled = target.selectionState != .all
                let expectedCurrentEnabled = target.selectionState == .all
                onToggleTarget(target.id, nextEnabled, expectedCurrentEnabled)
            } label: {
                view
            }
            .desktopGridCompactButton(isEnabled: !isBusy)
            .disabled(isBusy)
            .accessibilityLabel(target.label)
            .accessibilityValue(switchLabel(target.selectionState == .all ? .full : (target.selectionState == .partial ? .partial : .empty)))
            .help(helpText)
        }
    }

    private func inlineSkillChip(_ skill: GroupCardSkill) -> some View {
        Button {
            onToggleSkill(skill.id, !skill.isEnabled)
        } label: {
            skillToggle(
                skill.label,
                sourceTitle: skill.sourceTitle,
                highlightQuery: skill.highlightQuery,
                privateNote: skill.privateNote,
                isOn: skill.isEnabled
            )
        }
        .desktopGridCompactButton(isEnabled: !isBusy)
        .disabled(isBusy)
        .accessibilityLabel(skill.label)
        .accessibilityValue(switchLabel(skill.isEnabled ? .full : .empty))
        .modifier(OptionalHelpModifier(text: skill.privateNote))
    }

    private func skillRowOverflowAndVisibleCount(
        skills: [GroupCardSkill],
        loading: Bool,
        isReadOnly: Bool
    ) -> (isOverflowing: Bool, visibleCount: Int) {
        guard !loading, !skills.isEmpty else {
            return (false, skills.count)
        }
        let estimatedCardWidth: CGFloat = scale == .menu ? 344 : 304
        let availableWidth = max(120, estimatedCardWidth - (scale.cardInset * 2))
        let leadingWidth: CGFloat = isReadOnly ? 0 : (scale.triStateWidth + scale.rowSpacing)
        let horizontalPadding = max(6, scale.cardInset - 2) * 2
        let noteIndicatorWidth = GroupCardTextWidthCache.noteIconWidth + 5
        let sliceLimit = availableWidth + 140
        var currentWidth = leadingWidth
        var isOverflowing = false
        var visibleCount = 0

        for (index, skill) in skills.enumerated() {
            let labelWidth = GroupCardTextWidthCache.width(for: skill.label, fontSize: scale.chipFontSize)
            var chipWidth = labelWidth + horizontalPadding
            if let note = skill.privateNote?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                chipWidth += noteIndicatorWidth
            }
            if let sourceTitle = skill.sourceTitle, !sourceTitle.isEmpty {
                let badgeWidth = min(96, GroupCardTextWidthCache.width(for: sourceTitle, fontSize: max(9, scale.chipFontSize - 2)) + 8)
                chipWidth += 5 + badgeWidth
            }
            let addition = (index == 0 ? 0 : scale.rowSpacing) + chipWidth
            currentWidth += addition
            if currentWidth > availableWidth + 0.5 {
                isOverflowing = true
            }
            visibleCount = index + 1
            if currentWidth > sliceLimit {
                break
            }
        }
        return (isOverflowing, min(skills.count, max(1, visibleCount)))
    }

    private func sectionHeader(
        section: BodySection,
        title: String,
        selection: SelectionState,
        itemsProvider: @escaping () -> [RowItem],
        compact: Bool,
        loading: Bool,
        isReadOnly: Bool = false,
        isOverflowing: Bool,
        onToggleAll: @escaping () -> Void,
        action: @escaping (String, Bool, Bool) -> Void
    ) -> some View {
        HStack(spacing: 8) {
            if isOverflowing {
                Button {
                    openOverflowSection = section
                } label: {
                    sectionHeaderLabel(title: title, isOverflowing: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .popover(
                    isPresented: overflowPopoverBinding(for: section),
                    attachmentAnchor: .rect(.bounds),
                    arrowEdge: .top
                ) {
                    overflowPopover(
                        title: title,
                        selection: selection,
                        items: itemsProvider(),
                        compact: compact,
                        loading: loading,
                        isReadOnly: isReadOnly,
                        onToggleAll: onToggleAll,
                        action: action
                    )
                }
            } else {
                sectionHeaderLabel(title: title, isOverflowing: false)
            }
            Spacer(minLength: 8)
        }
        .padding(.horizontal, scale.sectionHorizontalPadding)
        .padding(.top, scale.sectionTopPadding)
    }

    private func sectionHeaderLabel(title: String, isOverflowing: Bool) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.system(size: scale.sectionLabelSize, weight: .regular))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
                .textCase(.uppercase)
            if isOverflowing {
                Image(systemName: "chevron.down")
                    .font(.system(size: max(8, scale.sectionLabelSize - 3), weight: .semibold))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
            }
        }
        .contentShape(Rectangle())
    }

    private func overflowPopoverBinding(for section: BodySection) -> Binding<Bool> {
        Binding(
            get: {
                openOverflowSection == section
            },
            set: { isPresented in
                if isPresented {
                    openOverflowSection = section
                } else if openOverflowSection == section {
                    openOverflowSection = nil
                }
            }
        )
    }

    @ViewBuilder
    private func sectionItemView(
        item: RowItem,
        compact: Bool,
        isReadOnly: Bool,
        action: @escaping (String, Bool, Bool) -> Void
    ) -> some View {
        if isReadOnly {
            Group {
                if compact {
                    targetToggle(
                        targetId: item.id,
                        fallbackText: item.shortLabel,
                        accessibilityLabel: item.label,
                        selectionState: item.selectionState
                    )
                } else {
                    skillToggle(
                        item.label,
                        sourceTitle: item.sourceTitle,
                        highlightQuery: item.highlightQuery,
                        privateNote: item.privateNote,
                        isOn: item.isEnabled
                    )
                }
            }
            .accessibilityLabel(item.label)
            .help(compact && item.selectionState == .partial
                  ? t("virtual_group.agent.partial_tooltip", item.label)
                  : (item.privateNote ?? ""))
        } else {
            sectionItemButton(item: item, compact: compact, action: action)
        }
    }

    private func sectionItemButton(
        item: RowItem,
        compact: Bool,
        action: @escaping (String, Bool, Bool) -> Void
    ) -> some View {
        let helpText: String? = compact
            ? (item.selectionState == .partial ? t("virtual_group.agent.partial_tooltip", item.label) : item.label)
            : (item.privateNote?.isEmpty == false ? item.privateNote : nil)
        return Button {
            if compact {
                let nextEnabled = item.selectionState != .all
                let expectedCurrentEnabled = item.selectionState == .all
                action(item.id, nextEnabled, expectedCurrentEnabled)
            } else {
                action(item.id, !item.isEnabled, item.isEnabled)
            }
        } label: {
            if compact {
                targetToggle(
                    targetId: item.id,
                    fallbackText: item.shortLabel,
                    accessibilityLabel: item.label,
                    selectionState: item.selectionState
                )
            } else {
                skillToggle(
                    item.label,
                    sourceTitle: item.sourceTitle,
                    highlightQuery: item.highlightQuery,
                    privateNote: item.privateNote,
                    isOn: item.isEnabled
                )
            }
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .desktopMotionChip(
            kind: .pill,
            theme: theme,
            accent: accent,
            isEnabled: !isBusy,
            isSelected: compact ? item.selectionState == .all : item.isEnabled
        )
        .disabled(isBusy)
        .accessibilityLabel(item.label)
        .modifier(OptionalHelpModifier(text: helpText))
    }

    private func overflowPopover(
        title: String,
        selection: SelectionState,
        items: [RowItem],
        compact: Bool,
        loading: Bool,
        isReadOnly: Bool = false,
        onToggleAll: @escaping () -> Void,
        action: @escaping (String, Bool, Bool) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: scale.sectionLabelSize, weight: .regular))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
                .textCase(.uppercase)

            ViewThatFits(in: .vertical) {
                overflowItemGrid(
                    selection: selection,
                    items: items,
                    compact: compact,
                    loading: loading,
                    isReadOnly: isReadOnly,
                    onToggleAll: onToggleAll,
                    action: action
                )
                .fixedSize(horizontal: false, vertical: true)

                ScrollView(.vertical, showsIndicators: true) {
                    overflowItemGrid(
                        selection: selection,
                        items: items,
                        compact: compact,
                        loading: loading,
                        isReadOnly: isReadOnly,
                        onToggleAll: onToggleAll,
                        action: action
                    )
                    .padding(.trailing, 4)
                }
                .frame(height: 230)
            }
        }
        .padding(12)
        .frame(width: overflowPopoverWidth, alignment: .topLeading)
        .frame(maxHeight: overflowPopoverMaxHeight, alignment: .topLeading)
        .background(AppTheme.pageBackground(for: theme))
    }

    private func overflowItemGrid(
        selection: SelectionState,
        items: [RowItem],
        compact: Bool,
        loading: Bool,
        isReadOnly: Bool = false,
        onToggleAll: @escaping () -> Void,
        action: @escaping (String, Bool, Bool) -> Void
    ) -> some View {
        WrappingHStack(horizontalSpacing: scale.rowSpacing, verticalSpacing: scale.rowSpacing) {
            if !isReadOnly {
                triStateSwitch(selection, loading: loading, action: onToggleAll)
            }
            if loading {
                ForEach(0..<3, id: \.self) { _ in
                    loadingPill
                }
            } else {
                ForEach(items, id: \.id) { item in
                    sectionItemView(item: item, compact: compact, isReadOnly: isReadOnly, action: action)
                        .frame(maxWidth: overflowPopoverWidth - 32, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(isBusy ? 0.68 : 1.0)
        .allowsHitTesting(!isBusy)
    }

    private var skillSectionCountText: String? {
        guard !card.skills.isEmpty else {
            return nil
        }
        return countText(card.skills.count)
    }

    private func sectionTitleText(baseTitle: String, compact: Bool) -> String {
        guard !compact, let count = skillSectionCountText else {
            return baseTitle
        }
        return "\(baseTitle) (\(count))"
    }

    private var minimumHeight: CGFloat? {
        if displayMode.reservesMinimumHeight {
            return scale.minHeight
        }
        return nil
    }

    private var showsLoadingStatPlaceholders: Bool {
        displayMode.showsLoadingStatPlaceholders && (card.skillsLoading || card.targetsLoading)
    }

    private func skillToggle(
        _ text: String,
        sourceTitle: String?,
        highlightQuery: String?,
        privateNote: String?,
        isOn: Bool
    ) -> some View {
        let trimmedNote = privateNote?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return HStack(spacing: 5) {
            highlightedSkillText(text, highlightQuery: highlightQuery)
                .font(.system(size: scale.chipFontSize, weight: .regular))
                .lineLimit(1)
            if !trimmedNote.isEmpty {
                Image(systemName: "note.text")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(AppTheme.textMuted(for: theme).opacity(0.85))
            }
            if let sourceTitle {
                Text(sourceTitle)
                    .font(.system(size: max(9, scale.chipFontSize - 2), weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 4)
                    .frame(maxWidth: 96, minHeight: max(12, scale.chipHeight - 14))
                    .background(
                        RoundedRectangle(cornerRadius: max(4, scale.cornerRadius - 5))
                            .fill(AppTheme.documentBlock(for: theme).opacity(0.55))
                    )
            }
        }
            .padding(.horizontal, max(6, scale.cardInset - 2))
            .frame(height: scale.chipHeight)
            .background(
                RoundedRectangle(cornerRadius: scale.cornerRadius - 2)
                    .fill(isOn ? AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.38 : 0.30) : AppTheme.documentBlock(for: theme))
            )
    }

    private func highlightedSkillText(_ text: String, highlightQuery: String?) -> Text {
        guard let highlightQuery,
              !highlightQuery.isEmpty,
              let range = text.range(of: highlightQuery, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return Text(text).foregroundStyle(AppTheme.textPrimary(for: theme))
        }

        let prefix = String(text[..<range.lowerBound])
        let match = String(text[range])
        let suffix = String(text[range.upperBound...])

        return Text(prefix).foregroundStyle(AppTheme.textPrimary(for: theme))
            + Text(match).foregroundStyle(AppTheme.brand(for: accent, in: theme))
            + Text(suffix).foregroundStyle(AppTheme.textPrimary(for: theme))
    }

    private func targetToggle(
        targetId: String,
        fallbackText: String,
        accessibilityLabel: String,
        selectionState: TargetSelectionTriState,
        presentation: TargetChipPresentation = .standalone
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: scale.cornerRadius - 2)
        let isOn = selectionState != .none
        let isFull = selectionState == .all
        let isPartial = selectionState == .partial
        // Keep full-alpha foreground so disabled opacity is applied cleanly once (no double-dimming).
        let foreground = targetForegroundColor(isOn: true)
        let cardFill = AppTheme.groupCardFill(for: theme)
        let enabledKeycapFill = theme == .dark
            ? (presentation.isHovered
                ? Color(red: 46.0 / 255.0, green: 46.0 / 255.0, blue: 52.0 / 255.0)
                : Color(red: 38.0 / 255.0, green: 38.0 / 255.0, blue: 43.0 / 255.0))
            : Color.white
        let enabledKeycapBorder = theme == .dark
            ? Color.white.opacity(presentation.isHovered ? 0.24 : 0.14)
            : Color.black.opacity(presentation.isHovered ? 0.20 : 0.11)
        let stackedOffBorder = theme == .dark
            ? Color.white.opacity(presentation.isHovered ? 0.16 : 0.095)
            : Color.black.opacity(presentation.isHovered ? 0.12 : 0.075)
        let showsStackedOffSurface = !isOn && (presentation.isOverlapping || presentation.isHovered)
        let offFill: Color = if presentation.isHovered {
            AppTheme.documentBlock(for: theme)
        } else if presentation.isOverlapping {
            cardFill
        } else {
            .clear
        }
        let iconHorizontalOffset: CGFloat = (presentation.isOverlapping && !presentation.isLastInHand && !presentation.isHovered) ? -1.5 : 0

        return ZStack {
            if isOn {
                shape.fill(enabledKeycapFill)
            } else if showsStackedOffSurface {
                shape.fill(offFill)
            }

            if let asset = AgentIconLibrary.renderAsset(
                for: targetId,
                foreground: foreground,
                isEnabled: isOn,
                theme: theme,
                cropToVisibleBounds: true
            ) {
                targetIcon(
                    asset: asset,
                    foreground: foreground,
                    selectionState: selectionState,
                    isHovered: presentation.isHovered
                )
                .offset(x: iconHorizontalOffset)
            } else {
                Text(fallbackText)
                    .font(.system(size: scale.targetFontSize, weight: .bold, design: .monospaced))
                    .foregroundStyle(targetFallbackTextColor(isOn: true))
                    .opacity(isOn ? 1.0 : (presentation.isHovered ? (theme == .dark ? 0.62 : 0.56) : (theme == .dark ? 0.42 : 0.35)))
                    .offset(x: iconHorizontalOffset)
            }
        }
        .frame(width: scale.targetSize, height: scale.targetSize)
        .overlay {
            if isPartial {
                shape
                    .stroke(
                        AppTheme.statusWarning(for: theme).opacity(theme == .dark ? 0.72 : 0.62),
                        style: StrokeStyle(lineWidth: 1, dash: [3, 2])
                    )
            } else if isFull {
                shape
                    .stroke(enabledKeycapBorder, lineWidth: presentation.isHovered ? 0.9 : 0.8)
            } else if showsStackedOffSurface {
                shape
                    .stroke(stackedOffBorder, lineWidth: 0.75)
            }
        }
        .overlay {
            if presentation.isInStackedHand && presentation.isOverlapping {
                // Magpie-style outer cutout ring in the card color cleanly separates stacked chips.
                shape
                    .inset(by: -0.75)
                    .stroke(cardFill, lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topTrailing) {
            if isPartial {
                Circle()
                    .fill(AppTheme.statusWarning(for: theme))
                    .frame(width: 6, height: 6)
                    .padding(3)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private func targetIcon(
        asset: AgentIconRenderAsset,
        foreground: NSColor,
        selectionState: TargetSelectionTriState,
        isHovered: Bool = false
    ) -> some View {
        let iconOpacity: Double = switch selectionState {
        case .all:
            1.0
        case .partial:
            0.85
        case .none:
            isHovered ? (theme == .dark ? 0.62 : 0.56) : (theme == .dark ? 0.42 : 0.35)
        }
        Image(nsImage: asset.image)
            .renderingMode(asset.usesTemplateRendering ? .template : .original)
            .resizable()
            .interpolation(.medium)
            .scaledToFit()
            .foregroundStyle(Color(nsColor: foreground))
            .opacity(iconOpacity)
            .padding(5.5)
    }

    private func targetForegroundColor(isOn: Bool) -> NSColor {
        switch theme {
        case .light:
            return isOn ? Self.lightOnForegroundNSColor : Self.lightOffForegroundNSColor
        case .dark:
            return isOn ? Self.darkOnForegroundNSColor : Self.darkOffForegroundNSColor
        }
    }

    private func targetFallbackTextColor(isOn: Bool) -> Color {
        AppTheme.textPrimary(for: theme).opacity(isOn ? 1.0 : 0.78)
    }

    private func triStateSwitch(_ selection: SelectionState, loading: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: scale.cornerRadius - 2)
                    .fill(switchFill(selection))
                if loading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(switchText(selection))
                } else {
                    Text(switchLabel(selection))
                        .font(.system(size: scale.triStateFontSize, weight: .bold))
                        .foregroundStyle(switchText(selection))
                }
            }
            .frame(width: scale.triStateWidth, height: scale.triStateHeight)
        }
        .desktopGridCompactButton(isEnabled: !isOperationBusy && !isConfigurationReadOnly)
        .disabled(isOperationBusy || isConfigurationReadOnly)
        .accessibilityLabel(switchLabel(selection))
    }

    private var loadingPill: some View {
        RoundedRectangle(cornerRadius: scale.cornerRadius - 2)
            .fill(AppTheme.documentBlock(for: theme))
            .frame(width: scale.targetSize, height: scale.targetSize)
            .overlay {
                ProgressView()
                    .controlSize(.small)
            }
    }

    private func statItem(icon: GroupCardStatIcon, text: String) -> some View {
        HStack(spacing: 4) {
            statIcon(icon)
            Text(text)
                .font(.system(size: scale.metaSize, weight: .medium))
        }
    }

    private func statIcon(_ icon: GroupCardStatIcon) -> some View {
        Group {
            if let image = icon.image {
                Image(nsImage: image)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 11, height: 11)
            }
        }
    }

    private func statPlaceholder(width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(AppTheme.documentBlock(for: theme))
            .frame(width: width, height: 11)
    }

    private func countText(_ value: Int) -> String {
        Self.decimalNumberFormatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    private var dashedDivider: some View {
        DashedDividerLine()
            .stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            .foregroundStyle(AppTheme.textMuted(for: theme).opacity(0.45))
            .frame(height: 1)
    }

    private func switchLabel(_ selection: SelectionState) -> String {
        switch selection {
        case .empty: return t("common.selection.off")
        case .partial: return t("common.selection.partial")
        case .full: return t("common.selection.on")
        }
    }

    private func switchFill(_ selection: SelectionState) -> Color {
        AppTheme.selectionControlFill(selection, for: theme)
    }

    private func switchText(_ selection: SelectionState) -> Color {
        AppTheme.selectionControlText(selection, for: theme)
    }

    private func actionMenuButton(
        title: String,
        icon: ActionIcon,
        foreground: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            action()
        } label: {
            HStack(spacing: 8) {
                actionIcon(icon, size: 12)
                    .foregroundStyle(foreground)
                    .frame(width: 12, height: 12)

                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 8)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 30, maxHeight: 30, alignment: .leading)
            .background(Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func actionIcon(_ icon: ActionIcon, size: CGFloat) -> some View {
        if let image = icon.image(size: size) {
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

    private func resolvedActionMenuPlacementFromMouse() -> GroupCardActionMenuPlacement {
        let mouseLocation = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) else {
            return .below
        }
        let estimatedMenuHeight: CGFloat = 180
        let spaceBelow = mouseLocation.y - screen.visibleFrame.minY
        let spaceAbove = screen.visibleFrame.maxY - mouseLocation.y
        if spaceBelow >= estimatedMenuHeight {
            return .below
        }
        if spaceAbove >= estimatedMenuHeight {
            return .above
        }
        return spaceBelow >= spaceAbove ? .below : .above
    }

    private func setTagEditing(_ isEditing: Bool) {
        isEditingTags = isEditing
        if isEditing {
            isDeletingTags = false
            NotificationCenter.default.post(
                name: .groupTagEditorRequested,
                object: nil,
                userInfo: ["sourceId": card.id]
            )
        }
    }

    private func openPath(_ path: String) {
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.open(url)
    }
}

private struct CardOpenGestureModifier: ViewModifier {
    let isEnabled: Bool
    let isBusy: Bool
    let onOpen: (() -> Void)?

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content.gesture(
                TapGesture().onEnded {
                    guard !isBusy else { return }
                    onOpen?()
                }
            )
        } else {
            content
        }
    }
}

struct GroupCardStatusBadge: View {
    enum BadgeKind: Equatable {
        case securityWarning
        case diagnosticWarning
        case error
    }

    @Environment(\.homeScrollInteractionGate) private var scrollGate
    let kind: BadgeKind
    let count: Int
    let detail: SharedGroupCard.StatusBadgeDetail?
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let locale: Locale
    let usesButtonAction: Bool
    let canTapToInspect: Bool
    let onInspect: (() -> Void)?

    @State private var isHovered = false
    @State private var isPopoverPresented = false
    @State private var hoverOpenTask: Task<Void, Never>?
    @State private var hoverDismissTask: Task<Void, Never>?
    @State private var hoverToken = UUID()

    private var iconName: String {
        switch kind {
        case .securityWarning:
            return "shield.lefthalf.filled"
        case .diagnosticWarning:
            return "exclamationmark.circle.fill"
        case .error:
            return "xmark.circle.fill"
        }
    }

    private var tintColor: Color {
        switch kind {
        case .securityWarning, .diagnosticWarning:
            return AppTheme.statusWarning(for: theme)
        case .error:
            return AppTheme.statusError(for: theme)
        }
    }

    private var backgroundOpacity: Double {
        if isHovered {
            return theme == .dark ? 0.24 : 0.16
        }
        return theme == .dark ? 0.15 : 0.09
    }

    private var borderOpacity: Double {
        if isHovered {
            return theme == .dark ? 0.44 : 0.34
        }
        return theme == .dark ? 0.28 : 0.20
    }

    private var badgeTitle: String {
        switch kind {
        case .securityWarning:
            return L10n.string("group_card.badge.security.title", locale: locale, arguments: [count])
        case .diagnosticWarning:
            return L10n.string("group_card.badge.warning.title", locale: locale, arguments: [count])
        case .error:
            return L10n.string("group_card.badge.error.title", locale: locale, arguments: [count])
        }
    }

    private var fallbackBodyText: String {
        switch kind {
        case .securityWarning:
            return L10n.string("group_card.badge.security.hint", locale: locale)
        case .diagnosticWarning:
            return L10n.string("group_card.badge.warning.hint", locale: locale)
        case .error:
            return L10n.string("group_card.badge.error.hint", locale: locale)
        }
    }

    private var pillLabel: some View {
        HStack(spacing: 3) {
            Image(systemName: iconName)
                .font(.system(size: 10.5, weight: .semibold))
            Text("\(count)")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
        }
        .foregroundStyle(tintColor)
        .padding(.horizontal, 6)
        .frame(height: 19)
        .background(tintColor.opacity(backgroundOpacity))
        .clipShape(Capsule())
        .overlay {
            Capsule()
                .stroke(tintColor.opacity(borderOpacity), lineWidth: 0.5)
        }
        .fixedSize()
        .contentShape(Capsule())
    }

    var body: some View {
        Group {
            if usesButtonAction, let onInspect {
                Button {
                    cancelHoverTasks()
                    isPopoverPresented = false
                    onInspect()
                } label: {
                    pillLabel
                }
                .buttonStyle(.plain)
            } else {
                pillLabel
            }
        }
        .onHover { hovering in
            handleHover(hovering)
        }
        .popover(
            isPresented: $isPopoverPresented,
            attachmentAnchor: .point(.top),
            arrowEdge: .bottom
        ) {
            popoverBody
                .onHover { insidePopover in
                    hoverDismissTask?.cancel()
                    hoverDismissTask = nil
                    if !insidePopover && !isHovered {
                        hoverDismissTask = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(140))
                            guard !Task.isCancelled else { return }
                            isPopoverPresented = false
                            hoverDismissTask = nil
                        }
                    }
                }
        }
        .accessibilityLabel(badgeTitle)
        .zIndex(isPopoverPresented ? 25 : 0)
        .onDisappear {
            scrollGate.clearPendingHoverResume(token: hoverToken)
            cancelHoverTasks()
        }
    }

    private func handleHover(_ hovering: Bool) {
        if hovering {
            if scrollGate.isScrolling {
                scrollGate.registerPendingHoverResume(token: hoverToken) {
                    handleHover(true)
                }
                return
            }
            scrollGate.clearPendingHoverResume(token: hoverToken)
        } else {
            scrollGate.clearPendingHoverResume(token: hoverToken)
        }
        if isHovered != hovering {
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        hoverOpenTask?.cancel()
        hoverOpenTask = nil
        hoverDismissTask?.cancel()
        hoverDismissTask = nil

        if hovering {
            hoverOpenTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled, !scrollGate.isScrolling else { return }
                isPopoverPresented = true
                hoverOpenTask = nil
            }
        } else if isPopoverPresented {
            hoverDismissTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled else { return }
                isPopoverPresented = false
                hoverDismissTask = nil
            }
        }
    }

    private var popoverBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: iconName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tintColor)
                Text(badgeTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                Spacer(minLength: 0)
            }

            if let findings = detail?.findings, !findings.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(findings.prefix(3)) { finding in
                        HStack(spacing: 6) {
                            Text(finding.kindLabel)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(tintColor)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(tintColor.opacity(theme == .dark ? 0.16 : 0.10))
                                .clipShape(Capsule())
                                .fixedSize()
                            Text(finding.location)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(AppTheme.textMuted(for: theme))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    if count > findings.prefix(3).count {
                        Text(L10n.string("security.scan.more_findings", locale: locale, arguments: [count - findings.prefix(3).count]))
                            .font(.system(size: 10, weight: .regular))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                    }
                }
            } else {
                Text(fallbackBodyText)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if canTapToInspect, let onInspect {
                Button {
                    cancelHoverTasks()
                    isPopoverPresented = false
                    onInspect()
                } label: {
                    HStack(spacing: 4) {
                        Text(L10n.string("group_card.badge.inspect_action", locale: locale))
                            .font(.system(size: 10.5, weight: .semibold))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .frame(width: 248, alignment: .leading)
        .background(AppTheme.surface(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
        .shadow(color: AppTheme.controlShadow(for: theme), radius: 6, x: 0, y: 3)
    }

    private func cancelHoverTasks() {
        hoverOpenTask?.cancel()
        hoverOpenTask = nil
        hoverDismissTask?.cancel()
        hoverDismissTask = nil
    }
}

struct OriginalNameInfoIcon: View {
    @Environment(\.homeScrollInteractionGate) private var scrollGate
    let text: String
    let theme: DesktopThemeMode

    static let tooltipMinWidth: CGFloat = 96
    static let tooltipMaxWidth: CGFloat = 280

    @State private var isHovered = false
    @State private var hoverDismissTask: Task<Void, Never>?
    @State private var hoverToken = UUID()

    var body: some View {
        Image(systemName: "info.circle")
            .font(.system(size: 12))
            .foregroundStyle(AppTheme.textMuted(for: theme))
            .frame(width: 18, height: 18)
            .contentShape(Rectangle())
            .onHover { hovering in
                handleHover(hovering)
            }
            .popover(
                isPresented: $isHovered,
                attachmentAnchor: .point(.top),
                arrowEdge: .bottom
            ) {
                Text(text)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(width: Self.tooltipWidth(for: text), alignment: .leading)
                    .background(AppTheme.surface(for: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                    }
                    .shadow(color: AppTheme.controlShadow(for: theme), radius: 4, x: 0, y: 2)
            }
            .accessibilityLabel(text)
            .zIndex(isHovered ? 20 : 0)
            .onDisappear {
                scrollGate.clearPendingHoverResume(token: hoverToken)
                hoverDismissTask?.cancel()
                hoverDismissTask = nil
            }
    }

    private func handleHover(_ hovering: Bool) {
        hoverDismissTask?.cancel()
        hoverDismissTask = nil

        if hovering {
            if scrollGate.isScrolling {
                scrollGate.registerPendingHoverResume(token: hoverToken) {
                    handleHover(true)
                }
                return
            }
            scrollGate.clearPendingHoverResume(token: hoverToken)
            isHovered = !text.isEmpty
            return
        }

        scrollGate.clearPendingHoverResume(token: hoverToken)
        guard isHovered else { return }
        hoverDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else {
                return
            }
            isHovered = false
            hoverDismissTask = nil
        }
    }

    static func tooltipWidth(for text: String) -> CGFloat {
        let normalizedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedText.isEmpty else {
            return tooltipMinWidth
        }
        let font = NSFont.systemFont(ofSize: 11, weight: .regular)
        let measuredWidth = ceil((normalizedText as NSString).size(withAttributes: [.font: font]).width) + 16
        return min(max(measuredWidth, tooltipMinWidth), tooltipMaxWidth)
    }
}

extension SharedGroupCard {
    static func resolvedSummaryKind(
        hasEditableTags: Bool,
        hasReadOnlyTags: Bool,
        hasRecommendationSummary: Bool
    ) -> SummaryKind? {
        if hasRecommendationSummary {
            return .recommendation
        }
        if hasEditableTags {
            return .editableTags
        }
        if hasReadOnlyTags {
            return .readOnlyTags
        }
        return nil
    }

    static func visibleHeaderStatKinds(stats: GroupCardStats) -> [HeaderStatKind] {
        var kinds: [HeaderStatKind] = []
        if stats.downloadCount != nil {
            kinds.append(.downloads)
        }
        if stats.starCount != nil {
            kinds.append(.star)
        }
        if stats.githubURL != nil {
            kinds.append(.github)
        }
        if stats.localPath != nil {
            kinds.append(.localFile)
        }
        return kinds
    }

    static func showsInlineHeaderStats(displayMode: GroupCardDisplayMode) -> Bool {
        false
    }

    static let groupNoteSlotHeight: CGFloat = 18

    static func reservesGroupNoteSlot(displayMode: GroupCardDisplayMode) -> Bool {
        displayMode == .homeComfortable || displayMode == .homeCompact
    }

    static func reservesHeaderStatsRow(
        card: GroupCardModel,
        displayMode: GroupCardDisplayMode
    ) -> Bool {
        return displayMode.showsMetaLine && (
            card.isVirtualGroup
                || card.isLegacyFrozenCollection
                || card.isLiveLocalSource
                || card.movedOutLeafCount > 0
                || card.headerMetaLine?.isEmpty == false
                || !visibleHeaderStatKinds(stats: card.stats).isEmpty
                || (displayMode.showsLoadingStatPlaceholders && (card.skillsLoading || card.targetsLoading))
        )
    }

    static func showsHeaderDivider(
        card: GroupCardModel,
        displayMode: GroupCardDisplayMode
    ) -> Bool {
        displayMode.showsHeaderDivider && reservesHeaderStatsRow(card: card, displayMode: displayMode)
    }

    static func recommendationBadgeAccent(tagId: String) -> DesktopAccentColor {
        switch tagId {
        case "general":
            return .blue
        case "development":
            return .green
        case "design":
            return .pink
        case "creation":
            return .orange
        case "marketing":
            return .purple
        case "research":
            return .yellow
        case "automation":
            return .orange
        case "teamwork":
            return .blue
        default:
            return .blue
        }
    }


    static func showsOriginalNameIndicator(title: String, originalDisplayName: String?) -> Bool {
        guard let originalDisplayName else {
            return false
        }
        let normalizedOriginal = originalDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return !normalizedOriginal.isEmpty && normalizedTitle != normalizedOriginal
    }

    static func originalNameHelpText(card: GroupCardModel, locale: Locale) -> String? {
        guard showsOriginalNameIndicator(title: card.title, originalDisplayName: card.originalDisplayName) else {
            return nil
        }
        guard let original = card.originalDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !original.isEmpty else {
            return nil
        }
        return original
    }

    static func contentSectionOrder(
        showsSummary: Bool,
        displayMode: GroupCardDisplayMode,
        skillsCollapsed: Bool
    ) -> [BodySection] {
        var sections: [BodySection] = [.agents]
        if !displayMode.supportsCollapsedSkills || !skillsCollapsed {
            sections.append(.skills)
        }
        if showsSummary {
            sections.append(.summary)
        }
        return sections
    }

    static func busyOverlayScrimColor(for theme: DesktopThemeMode) -> Color {
        switch theme {
        case .dark:
            return Color.black.opacity(0.24)
        case .light:
            return Color.white.opacity(0.64)
        }
    }

    static func busyOverlayBadgeBackground(for theme: DesktopThemeMode) -> Color {
        AppTheme.documentBlock(for: theme)
    }

    static func condensedNoteText(_ note: String) -> String {
        guard note.contains("\n") || note.contains("\r") else {
            return note
        }
        return note
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    static func busyOverlayBadgeShadowColor(for theme: DesktopThemeMode) -> Color {
        switch theme {
        case .dark:
            return Color.black.opacity(0.28)
        case .light:
            return Color.black.opacity(0.10)
        }
    }
}

private struct DashedDividerLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

@MainActor
private enum GroupCardStatIcon {
    case skills
    case downloads
    case star
    case github
    case localFile

    var image: NSImage? {
        switch self {
        case .skills:
            return GroupMetadataIconLibrary.image(for: .skills)
        case .downloads:
            return GroupMetadataIconLibrary.image(for: .download)
        case .star:
            return GroupMetadataIconLibrary.image(for: .star)
        case .github:
            return GroupMetadataIconLibrary.image(for: .github)
        case .localFile:
            return GroupMetadataIconLibrary.image(for: .localFile)
        }
    }
}

@MainActor
private enum GroupCardTextWidthCache {
    private struct Key: Hashable {
        let text: String
        let fontSizeTenths: Int
    }

    private static var cache: [Key: CGFloat] = [:]
    private static var fontsByTenths: [Int: NSFont] = [:]
    static let noteIconWidth: CGFloat = {
        let config = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .medium)
        let width = NSImage(systemSymbolName: "note.text", accessibilityDescription: nil)?
            .withSymbolConfiguration(config)?
            .size.width ?? 12.5
        return ceil(max(12.0, width))
    }()

    static func width(for text: String, fontSize: CGFloat) -> CGFloat {
        let tenths = Int((fontSize * 10).rounded())
        let key = Key(text: text, fontSizeTenths: tenths)
        if let cached = cache[key] {
            return cached
        }
        let font: NSFont
        if let cachedFont = fontsByTenths[tenths] {
            font = cachedFont
        } else {
            font = NSFont.systemFont(ofSize: fontSize, weight: .regular)
            fontsByTenths[tenths] = font
        }
        let measured = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        if cache.count >= 4096 {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = measured
        return measured
    }
}

private struct OptionalHelpModifier: ViewModifier {
    let text: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let text, !text.isEmpty {
            content.help(text)
        } else {
            content
        }
    }
}

private struct ConditionalSkillsCollapseAnimation: ViewModifier {
    let enabled: Bool
    let value: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.animation(.easeInOut(duration: 0.18), value: value)
        } else {
            content
        }
    }
}

private struct ConditionalHoverModifier: ViewModifier {
    let isEnabled: Bool
    let perform: (Bool) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content.onHover(perform: perform)
        } else {
            content
        }
    }
}

private struct ConditionalHandAnimationModifier: ViewModifier {
    let isEnabled: Bool
    let value: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content.animation(
                .timingCurve(0.23, 1, 0.32, 1, duration: 0.16),
                value: value
            )
        } else {
            content
        }
    }
}

/// Isolates editable tag strip hover state from `SharedGroupCard` so hovering tags
/// during vertical scroll never invalidates the parent card body or swaps the entire
/// `EditableGroupTagSection` view tree until the user actually enters edit/delete mode.
private struct GroupCardTagSummaryView: View {
    @Environment(\.locale) private var locale
    @Environment(\.homeScrollInteractionGate) private var scrollGate

    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let controlHeight: CGFloat
    let cornerRadius: CGFloat
    let tagItems: [GroupTagDisplayItem]
    let suggestions: [GroupTagDisplayItem]
    let canAddMore: Bool
    let isEditing: Bool
    let isDeleteMode: Bool
    let onEditingChange: (Bool) -> Void
    let onCreate: ((String, DesktopAccentColor?) -> GroupTagMutationResult)?
    let onDelete: ((GroupTagDisplayItem) -> Void)?
    let onSelect: ((GroupTagDisplayItem) -> Void)?

    @State private var isStripHovered = false
    @State private var hoverIntentTask: Task<Void, Never>?
    @State private var hoverToken = UUID()

    private var showsInlineAddButton: Bool {
        guard onCreate != nil, !isDeleteMode, canAddMore else { return false }
        return tagItems.isEmpty || isStripHovered
    }

    var body: some View {
        Group {
            if isEditing || isDeleteMode {
                EditableGroupTagSection(
                    theme: theme,
                    accent: accent,
                    controlHeight: controlHeight,
                    cornerRadius: cornerRadius,
                    inputWidth: GroupCardTagMetrics.inputWidth,
                    tagItems: tagItems,
                    suggestions: suggestions,
                    canAddMore: canAddMore,
                    isEditing: isEditing,
                    isDeleteMode: isDeleteMode,
                    pillHeight: GroupCardTagMetrics.pillHeight,
                    fontSize: GroupCardTagMetrics.fontSize,
                    iconSize: GroupCardTagMetrics.iconSize,
                    rowSpacing: GroupCardTagMetrics.rowSpacing,
                    onEditingChange: onEditingChange,
                    onCreate: onCreate,
                    onDelete: onDelete,
                    onSelect: onSelect
                )
            } else {
                compactTagDisplayRow
            }
        }
        .onDisappear {
            scrollGate.clearPendingHoverResume(token: hoverToken)
            hoverIntentTask?.cancel()
            hoverIntentTask = nil
            isStripHovered = false
        }
    }

    private var compactTagDisplayRow: some View {
        HStack(spacing: GroupCardTagMetrics.rowSpacing) {
            if showsInlineAddButton {
                inlineAddTagButton
            }
            if !tagItems.isEmpty {
                ForEach(tagItems) { item in
                    Button {
                        onSelect?(item)
                    } label: {
                        Text("#\(item.title)")
                            .font(.system(size: GroupCardTagMetrics.fontSize, weight: .regular))
                            .foregroundStyle(AppTheme.brand(for: item.accent, in: theme))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, GroupCardTagMetrics.horizontalPadding)
                            .padding(.vertical, GroupCardTagMetrics.verticalPadding)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("#\(item.title)")
                }
            }
        }
        .frame(
            maxWidth: .infinity,
            minHeight: GroupCardTagMetrics.pillHeight,
            maxHeight: GroupCardTagMetrics.pillHeight,
            alignment: .leading
        )
        .contentShape(Rectangle())
        .clipped()
        .modifier(
            ConditionalHoverModifier(isEnabled: canAddMore && !tagItems.isEmpty) { hovering in
                handleStripHover(hovering)
            }
        )
    }

    private var inlineAddTagButton: some View {
        let shape = RoundedRectangle(cornerRadius: max(6, cornerRadius - 2))
        return Button {
            guard canAddMore else { return }
            onEditingChange(true)
        } label: {
            ZStack {
                shape.fill(AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.28 : 0.18))
                if let image = ActionIcon.plus.image(size: 10) {
                    Image(nsImage: image)
                        .renderingMode(.template)
                        .resizable()
                        .interpolation(.medium)
                        .scaledToFit()
                        .frame(width: GroupCardTagMetrics.iconSize, height: GroupCardTagMetrics.iconSize)
                        .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                }
            }
            .frame(width: GroupCardTagMetrics.pillHeight, height: GroupCardTagMetrics.pillHeight)
            .overlay {
                shape.stroke(AppTheme.brand(for: accent, in: theme).opacity(0.35), lineWidth: 0.5)
            }
        }
        .desktopGridCompactButton(isEnabled: canAddMore)
        .help(L10n.string("group_tag.action.add", locale: locale))
    }

    private func handleStripHover(_ hovering: Bool) {
        hoverIntentTask?.cancel()
        hoverIntentTask = nil
        if hovering {
            if scrollGate.isScrolling {
                scrollGate.registerPendingHoverResume(token: hoverToken) {
                    handleStripHover(true)
                }
                return
            }
            scrollGate.clearPendingHoverResume(token: hoverToken)
            guard !isStripHovered else { return }
            hoverIntentTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(90))
                guard !Task.isCancelled, !scrollGate.isScrolling else { return }
                isStripHovered = true
                hoverIntentTask = nil
            }
        } else {
            scrollGate.clearPendingHoverResume(token: hoverToken)
            if isStripHovered {
                hoverIntentTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(160))
                    guard !Task.isCancelled else { return }
                    isStripHovered = false
                    hoverIntentTask = nil
                }
            }
        }
    }
}

enum HorizontalStripScrollAxisLock: Equatable, Sendable {
    case unlocked
    case horizontal
    case vertical
}

struct HorizontalStripWheelDecision: Equatable, Sendable {
    let nextOffset: CGFloat
    let didMove: Bool
    let shouldRequestExpand: Bool
    let shouldConsume: Bool
    let nextAxisLock: HorizontalStripScrollAxisLock
}

enum HorizontalStripScrollMath {
    nonisolated static func maxOffset(contentWidth: CGFloat, containerWidth: CGFloat) -> CGFloat {
        max(0, contentWidth - containerWidth)
    }

    nonisolated static func clampedOffset(
        current: CGFloat,
        deltaX: CGFloat,
        contentWidth: CGFloat,
        containerWidth: CGFloat
    ) -> CGFloat {
        let limit = maxOffset(contentWidth: contentWidth, containerWidth: containerWidth)
        guard limit > 0.5 else { return 0 }
        return min(limit, max(0, current - deltaX))
    }

    nonisolated static func resolvedHorizontalDelta(
        scrollingDeltaX: CGFloat,
        scrollingDeltaY: CGFloat,
        hasPreciseScrollingDeltas: Bool,
        isShiftPressed: Bool
    ) -> CGFloat? {
        let scale: CGFloat = hasPreciseScrollingDeltas ? 1.0 : 16.0
        if abs(scrollingDeltaX) > 0.01 && abs(scrollingDeltaX) >= abs(scrollingDeltaY) * 1.15 {
            return scrollingDeltaX * scale
        }
        if isShiftPressed && abs(scrollingDeltaY) > 0.01 {
            return scrollingDeltaY * scale
        }
        return nil
    }

    nonisolated static func evaluateWheel(
        currentOffset: CGFloat,
        contentWidth: CGFloat,
        containerWidth: CGFloat,
        canRevealMore: Bool,
        pendingExpansion: Bool,
        axisLock: HorizontalStripScrollAxisLock,
        scrollingDeltaX: CGFloat,
        scrollingDeltaY: CGFloat,
        hasPreciseScrollingDeltas: Bool,
        isShiftPressed: Bool,
        hasGesturePhase: Bool = true,
        isGestureStart: Bool,
        isGestureComplete: Bool
    ) -> HorizontalStripWheelDecision {
        let limit = maxOffset(contentWidth: contentWidth, containerWidth: containerWidth)
        let effectiveLock: HorizontalStripScrollAxisLock = (!hasGesturePhase || isGestureStart) ? .unlocked : axisLock

        func passThrough(nextLock: HorizontalStripScrollAxisLock) -> HorizontalStripWheelDecision {
            HorizontalStripWheelDecision(
                nextOffset: currentOffset,
                didMove: false,
                shouldRequestExpand: false,
                shouldConsume: false,
                nextAxisLock: (!hasGesturePhase || isGestureComplete) ? .unlocked : nextLock
            )
        }

        let scale: CGFloat = hasPreciseScrollingDeltas ? 1.0 : 16.0
        let deltaX: CGFloat
        let shouldPersistHorizontalLock: Bool
        if isShiftPressed && abs(scrollingDeltaY) > 0.01 {
            guard limit > 0.5 || canRevealMore else {
                return passThrough(nextLock: .unlocked)
            }
            deltaX = scrollingDeltaY * scale
            shouldPersistHorizontalLock = false
        } else if effectiveLock == .vertical {
            return passThrough(nextLock: .vertical)
        } else if effectiveLock == .horizontal {
            guard abs(scrollingDeltaX) > 0.01 else {
                return passThrough(nextLock: .horizontal)
            }
            deltaX = scrollingDeltaX * scale
            shouldPersistHorizontalLock = hasGesturePhase
        } else {
            let absX = abs(scrollingDeltaX)
            let absY = abs(scrollingDeltaY)
            guard absX > 0.01 || absY > 0.01 else {
                return passThrough(nextLock: .unlocked)
            }
            if absX > 0.01 && absX >= absY * 1.15 {
                guard limit > 0.5 || canRevealMore else {
                    return passThrough(nextLock: .unlocked)
                }
                deltaX = scrollingDeltaX * scale
                shouldPersistHorizontalLock = hasGesturePhase
            } else {
                let lockAfterVertical: HorizontalStripScrollAxisLock = (hasGesturePhase && hasPreciseScrollingDeltas) ? .vertical : .unlocked
                return passThrough(nextLock: lockAfterVertical)
            }
        }

        let nextOffset = clampedOffset(
            current: currentOffset,
            deltaX: deltaX,
            contentWidth: contentWidth,
            containerWidth: containerWidth
        )
        let didMove = abs(nextOffset - currentOffset) > 0.01
        let shouldRequestExpand = deltaX < 0
            && canRevealMore
            && !pendingExpansion
            && (limit - nextOffset) < 160
        let shouldConsume = didMove || shouldRequestExpand
        let finalLock: HorizontalStripScrollAxisLock = (!shouldPersistHorizontalLock || isGestureComplete)
            ? .unlocked
            : .horizontal
        return HorizontalStripWheelDecision(
            nextOffset: nextOffset,
            didMove: didMove,
            shouldRequestExpand: shouldRequestExpand,
            shouldConsume: shouldConsume,
            nextAxisLock: finalLock
        )
    }
}

@MainActor
private final class StripOverflowMetrics {
    let token = UUID()
    var containerWidth: CGFloat = 0
    var contentWidth: CGFloat = 0
    var maxScrollOffset: CGFloat = 0
    var scrollOffset: CGFloat = 0
    var isHovered: Bool = false
    var canRevealMore: Bool = false
    var pendingExpansion: Bool = false
    var axisLock: HorizontalStripScrollAxisLock = .unlocked
    var onScrollExpandRequested: (() -> Bool)?
}

/// Process-wide single scroll-wheel monitor shared by all horizontal card strips.
/// Avoids installing/removing AppKit local event monitors dozens of times per second
/// as cards scroll under the cursor, while routing horizontal wheel events solely to
/// the currently hovered strip.
@MainActor
private final class HorizontalWheelEventDispatcher {
    typealias Handler = @MainActor (
        _ deltaX: CGFloat,
        _ deltaY: CGFloat,
        _ precise: Bool,
        _ shiftPressed: Bool,
        _ hasGesturePhase: Bool,
        _ isGestureStart: Bool,
        _ isGestureComplete: Bool
    ) -> Bool

    static let shared = HorizontalWheelEventDispatcher()

    nonisolated(unsafe) private var monitor: Any?
    private var activeToken: UUID?
    private var activeHandler: Handler?
    private var lastEventTimestamp: TimeInterval = 0
    private var teardownTask: Task<Void, Never>?

    deinit {
        stopMonitorImmediately()
    }

    func activate(token: UUID, handler: @escaping Handler) {
        teardownTask?.cancel()
        teardownTask = nil
        activeToken = token
        activeHandler = handler
        ensureMonitorInstalled()
    }

    func deactivate(token: UUID) {
        guard activeToken == token else { return }
        activeToken = nil
        activeHandler = nil
        lastEventTimestamp = 0
        teardownTask?.cancel()
        teardownTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard let self, !Task.isCancelled, self.activeToken == nil else { return }
            self.stopMonitorImmediately()
            self.teardownTask = nil
        }
    }

    private func ensureMonitorInstalled() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            if let eventWindow = event.window,
               let keyWindow = NSApp.keyWindow,
               eventWindow !== keyWindow {
                return event
            }
            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            let precise = event.hasPreciseScrollingDeltas
            let shiftPressed = event.modifierFlags.contains(.shift)
            let phase = event.phase
            let momentumPhase = event.momentumPhase
            let hasGesturePhase = phase != [] || momentumPhase != []
            let timestamp = event.timestamp
            let isGestureComplete = momentumPhase == .ended
                || momentumPhase == .cancelled
                || ((phase == .ended || phase == .cancelled) && momentumPhase == [])
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self else { return false }
                let timedOutReset = self.lastEventTimestamp > 0 && (timestamp - self.lastEventTimestamp) > 0.35
                self.lastEventTimestamp = isGestureComplete ? 0 : timestamp
                let isGestureStart = phase == .began || phase == .mayBegin || timedOutReset
                return self.activeHandler?(
                    dx,
                    dy,
                    precise,
                    shiftPressed,
                    hasGesturePhase,
                    isGestureStart,
                    isGestureComplete
                ) ?? false
            }
            return consumed ? nil : event
        }
    }

    nonisolated private func stopMonitorImmediately() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}

struct SharedHorizontalFadeScroll<Content: View>: View {
    @Environment(\.homeScrollInteractionGate) private var scrollGate

    let height: CGFloat
    let fadeWidth: CGFloat
    let fill: Color
    let contentPadding: CGFloat
    var showsTrailingFade: Bool = true
    var enablesHorizontalWheelScroll: Bool = false
    var canRevealMore: Bool = false
    var onOverflowChanged: ((Bool) -> Void)? = nil
    var onContainerWidthChanged: ((CGFloat) -> Void)? = nil
    var onScrollExpandRequested: (() -> Bool)? = nil
    @ViewBuilder let content: () -> Content

    @State private var metrics = StripOverflowMetrics()
    @State private var scrollOffset: CGFloat = 0
    @State private var hasTrailingContent: Bool?

    private var showsLeadingFade: Bool {
        enablesHorizontalWheelScroll && scrollOffset > 0.5
    }

    private var effectiveTrailingFade: Bool {
        if enablesHorizontalWheelScroll, let hasTrailingContent {
            return hasTrailingContent || canRevealMore
        }
        return showsTrailingFade
    }

    var body: some View {
        let _ = syncMetricsMetadata()
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { newWidth in
                metrics.containerWidth = newWidth
                onContainerWidthChanged?(newWidth)
                reconcileScrollMetrics()
            }
            .overlay(alignment: .leading) {
                content()
                    .padding(.horizontal, contentPadding)
                    .fixedSize(horizontal: true, vertical: false)
                    .offset(x: enablesHorizontalWheelScroll ? -scrollOffset : 0)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.width
                    } action: { newWidth in
                        metrics.contentWidth = newWidth
                        metrics.pendingExpansion = false
                        reconcileScrollMetrics()
                    }
            }
            .overlay(alignment: .leading) {
                if showsLeadingFade {
                    LinearGradient(
                        stops: [
                            .init(color: fill, location: 0),
                            .init(color: fill, location: 0.4),
                            .init(color: fill.opacity(0), location: 1)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: fadeWidth)
                    .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .trailing) {
                if effectiveTrailingFade {
                    LinearGradient(
                        stops: [
                            .init(color: fill.opacity(0), location: 0),
                            .init(color: fill, location: 0.6),
                            .init(color: fill, location: 1)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: fadeWidth)
                    .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .clipped()
            .modifier(
                ConditionalHoverModifier(isEnabled: enablesHorizontalWheelScroll) { hovering in
                    handleHover(hovering)
                }
            )
            .onChange(of: enablesHorizontalWheelScroll) { _, enabled in
                if !enabled {
                    metrics.isHovered = false
                    metrics.axisLock = .unlocked
                    HorizontalWheelEventDispatcher.shared.deactivate(token: metrics.token)
                }
            }
            .onDisappear {
                metrics.isHovered = false
                metrics.axisLock = .unlocked
                metrics.pendingExpansion = false
                HorizontalWheelEventDispatcher.shared.deactivate(token: metrics.token)
            }
    }

    private func syncMetricsMetadata() {
        metrics.canRevealMore = canRevealMore
        metrics.scrollOffset = scrollOffset
        metrics.onScrollExpandRequested = onScrollExpandRequested
    }

    private func handleHover(_ hovering: Bool) {
        guard enablesHorizontalWheelScroll else { return }
        metrics.isHovered = hovering
        if !hovering {
            metrics.axisLock = .unlocked
            HorizontalWheelEventDispatcher.shared.deactivate(token: metrics.token)
            return
        }
        updateWheelMonitor()
    }

    private func reconcileScrollMetrics() {
        guard metrics.containerWidth > 0, metrics.contentWidth > 0 else {
            return
        }
        let nextMax = HorizontalStripScrollMath.maxOffset(
            contentWidth: metrics.contentWidth,
            containerWidth: metrics.containerWidth
        )
        metrics.maxScrollOffset = nextMax
        if enablesHorizontalWheelScroll, scrollOffset > nextMax {
            scrollOffset = nextMax
            metrics.scrollOffset = nextMax
        }
        let nextTrailing = (nextMax - metrics.scrollOffset) > 0.5
        if enablesHorizontalWheelScroll, (hasTrailingContent ?? showsTrailingFade) != nextTrailing {
            hasTrailingContent = nextTrailing
        }
        onOverflowChanged?(nextMax > 0.5)
    }

    private func updateWheelMonitor() {
        guard enablesHorizontalWheelScroll, metrics.isHovered else {
            HorizontalWheelEventDispatcher.shared.deactivate(token: metrics.token)
            return
        }
        HorizontalWheelEventDispatcher.shared.activate(token: metrics.token) { scrollingDeltaX, scrollingDeltaY, hasPreciseScrollingDeltas, isShiftPressed, hasGesturePhase, isGestureStart, isGestureComplete in
            guard metrics.isHovered, !scrollGate.isScrolling else {
                metrics.axisLock = .unlocked
                return false
            }
            let decision = HorizontalStripScrollMath.evaluateWheel(
                currentOffset: metrics.scrollOffset,
                contentWidth: metrics.contentWidth,
                containerWidth: metrics.containerWidth,
                canRevealMore: metrics.canRevealMore,
                pendingExpansion: metrics.pendingExpansion,
                axisLock: metrics.axisLock,
                scrollingDeltaX: scrollingDeltaX,
                scrollingDeltaY: scrollingDeltaY,
                hasPreciseScrollingDeltas: hasPreciseScrollingDeltas,
                isShiftPressed: isShiftPressed,
                hasGesturePhase: hasGesturePhase,
                isGestureStart: isGestureStart,
                isGestureComplete: isGestureComplete
            )
            metrics.axisLock = decision.nextAxisLock
            var didRequestExpand = false
            if decision.shouldRequestExpand, metrics.onScrollExpandRequested?() == true {
                metrics.pendingExpansion = true
                didRequestExpand = true
            }
            if decision.didMove {
                metrics.scrollOffset = decision.nextOffset
                scrollOffset = decision.nextOffset
                let nextTrailing = (metrics.maxScrollOffset - decision.nextOffset) > 0.5
                if (hasTrailingContent ?? showsTrailingFade) != nextTrailing {
                    hasTrailingContent = nextTrailing
                }
            }
            return decision.didMove || didRequestExpand
        }
    }
}

struct AgentHandLayout: Equatable {
    static let defaultStackSpacing: CGFloat = -10
    static let minStackSpacing: CGFloat = -18
    static let defaultFanSpacing: CGFloat = 4

    let stackSpacing: CGFloat
    let fanSpacing: CGFloat
    let stackedWidth: CGFloat
    let fannedWidth: CGFloat
    let isOverflowing: Bool
    let maxVisibleCount: Int

    var canFanOnHover: Bool {
        fanSpacing > stackSpacing + 0.5
    }

    static func resolve(
        count: Int,
        chipSize: CGFloat,
        availableHandWidth: CGFloat,
        defaultStackSpacing: CGFloat = Self.defaultStackSpacing,
        minStackSpacing: CGFloat = Self.minStackSpacing,
        defaultFanSpacing: CGFloat = Self.defaultFanSpacing
    ) -> AgentHandLayout {
        guard count > 0 else {
            return AgentHandLayout(
                stackSpacing: 0,
                fanSpacing: 0,
                stackedWidth: 0,
                fannedWidth: 0,
                isOverflowing: false,
                maxVisibleCount: 0
            )
        }
        guard count > 1 else {
            return AgentHandLayout(
                stackSpacing: 0,
                fanSpacing: 0,
                stackedWidth: chipSize,
                fannedWidth: chipSize,
                isOverflowing: chipSize > availableHandWidth + 0.5,
                maxVisibleCount: 1
            )
        }

        let gaps = CGFloat(count - 1)
        let exactFitSpacing = floor((availableHandWidth - CGFloat(count) * chipSize) / gaps)
        let stackSpacing = min(defaultStackSpacing, max(minStackSpacing, exactFitSpacing))
        let fanSpacing = max(stackSpacing, min(defaultFanSpacing, exactFitSpacing))
        let stackedWidth = CGFloat(count) * chipSize + gaps * stackSpacing
        let fannedWidth = CGFloat(count) * chipSize + gaps * fanSpacing
        let isOverflowing = stackedWidth > availableHandWidth + 0.5
        let minPitch = max(1, chipSize + minStackSpacing)
        let visibleBudget = max(0, availableHandWidth + 24 - chipSize)
        let maxVisibleCount = min(count, max(1, Int(ceil(visibleBudget / minPitch)) + 1))

        return AgentHandLayout(
            stackSpacing: stackSpacing,
            fanSpacing: fanSpacing,
            stackedWidth: stackedWidth,
            fannedWidth: fannedWidth,
            isOverflowing: isOverflowing,
            maxVisibleCount: maxVisibleCount
        )
    }
}

private struct TargetChipPresentation: Equatable {
    let isInStackedHand: Bool
    let isOverlapping: Bool
    let isLastInHand: Bool
    let isHovered: Bool

    static let standalone = TargetChipPresentation(
        isInStackedHand: false,
        isOverlapping: false,
        isLastInHand: true,
        isHovered: false
    )
}

private struct GroupCardAgentHandRow<Header: View, LeadingControl: View, LoadingContent: View, ChipContent: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.homeScrollInteractionGate) private var scrollGate

    let targets: [GroupCardTarget]
    let isLoading: Bool
    let isReadOnly: Bool
    let showsSectionTitles: Bool
    let scale: GroupCardScale
    let handLeadingGap: CGFloat
    let fill: Color
    let isBusy: Bool
    @ViewBuilder let header: (Bool) -> Header
    @ViewBuilder let leadingControl: () -> LeadingControl
    @ViewBuilder let loadingContent: () -> LoadingContent
    @ViewBuilder let chipContent: (GroupCardTarget, TargetChipPresentation) -> ChipContent

    @State private var isHandHovered = false
    @State private var hoverIntentTask: Task<Void, Never>?
    @State private var hoverToken = UUID()

    var body: some View {
        let effectiveContainerWidth: CGFloat = scale == .menu ? 344 : 304
        let innerWidth = max(120, effectiveContainerWidth - (scale.cardInset * 2))
        let leadingWidth: CGFloat = isReadOnly ? 0 : (scale.triStateWidth + handLeadingGap)
        let availableHandWidth = max(scale.targetSize, innerWidth - leadingWidth)
        let layout = isLoading
            ? AgentHandLayout.resolve(count: 0, chipSize: scale.targetSize, availableHandWidth: availableHandWidth)
            : AgentHandLayout.resolve(count: targets.count, chipSize: scale.targetSize, availableHandWidth: availableHandWidth)
        let visibleTargets: [GroupCardTarget] = layout.maxVisibleCount < targets.count
            ? Array(targets.prefix(layout.maxVisibleCount))
            : targets
        let effectiveOverflow = (visibleTargets.count < targets.count) || layout.isOverflowing
        let canFan = layout.canFanOnHover
        let activeSpacing = (canFan && isHandHovered) ? layout.fanSpacing : layout.stackSpacing
        let isInStackedHand = visibleTargets.count > 1
        let isCurrentlyOverlapping = isInStackedHand && activeSpacing < -0.5
        let lastTargetId = visibleTargets.last?.id

        VStack(alignment: .leading, spacing: scale.rowSpacing) {
            if showsSectionTitles || effectiveOverflow {
                header(effectiveOverflow)
            }

            HStack(spacing: 0) {
                if !isReadOnly {
                    leadingControl()
                    Spacer()
                        .frame(width: handLeadingGap)
                }

                if isLoading {
                    loadingContent()
                } else {
                    HStack(spacing: activeSpacing) {
                        ForEach(visibleTargets) { target in
                            let presentation = TargetChipPresentation(
                                isInStackedHand: isInStackedHand,
                                isOverlapping: isCurrentlyOverlapping,
                                isLastInHand: target.id == lastTargetId,
                                isHovered: false
                            )
                            chipContent(target, presentation)
                        }
                    }
                    .modifier(
                        ConditionalHandAnimationModifier(
                            isEnabled: canFan && !reduceMotion,
                            value: isHandHovered
                        )
                    )
                    .contentShape(Rectangle())
                    .modifier(
                        ConditionalHoverModifier(isEnabled: canFan) { hovering in
                            handleStripHover(hovering)
                        }
                    )
                }
            }
            .padding(.horizontal, scale.cardInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: scale.targetScrollerHeight)
            .clipped()
            .overlay(alignment: .trailing) {
                if effectiveOverflow {
                    LinearGradient(
                        stops: [
                            .init(color: fill.opacity(0), location: 0),
                            .init(color: fill, location: 0.6),
                            .init(color: fill, location: 1)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: scale.fadeWidth)
                    .allowsHitTesting(false)
                }
            }
            .opacity(isBusy ? 0.68 : 1.0)
            .allowsHitTesting(!isBusy)
        }
        .onDisappear {
            scrollGate.clearPendingHoverResume(token: hoverToken)
            hoverIntentTask?.cancel()
            hoverIntentTask = nil
            isHandHovered = false
        }
    }

    private func handleStripHover(_ hovering: Bool) {
        hoverIntentTask?.cancel()
        hoverIntentTask = nil
        if hovering {
            if scrollGate.isScrolling {
                scrollGate.registerPendingHoverResume(token: hoverToken) {
                    handleStripHover(true)
                }
                return
            }
            scrollGate.clearPendingHoverResume(token: hoverToken)
            guard !isHandHovered else { return }
            hoverIntentTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(90))
                guard !Task.isCancelled, !scrollGate.isScrolling else { return }
                isHandHovered = true
                hoverIntentTask = nil
            }
        } else {
            scrollGate.clearPendingHoverResume(token: hoverToken)
            if isHandHovered {
                hoverIntentTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(80))
                    guard !Task.isCancelled else { return }
                    isHandHovered = false
                    hoverIntentTask = nil
                }
            }
        }
    }
}

private struct GroupCardOverflowRow<Header: View, RowContent: View>: View {
    let showsSectionTitles: Bool
    let estimatedOverflow: Bool
    let totalItemCount: Int
    let initialVisibleCount: Int
    let rowSpacing: CGFloat
    let height: CGFloat
    let fadeWidth: CGFloat
    let fill: Color
    let contentPadding: CGFloat
    let isBusy: Bool
    var enablesHorizontalWheelScroll: Bool = false
    @ViewBuilder let header: (Bool) -> Header
    @ViewBuilder let content: (Int) -> RowContent

    @State private var measuredOverflow: Bool?
    @State private var extraVisibleCount = 0

    private var canRevealMore: Bool {
        (initialVisibleCount + extraVisibleCount) < totalItemCount
    }

    private var effectiveOverflow: Bool {
        canRevealMore || (measuredOverflow ?? estimatedOverflow)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: rowSpacing) {
            if showsSectionTitles || effectiveOverflow {
                header(effectiveOverflow)
            }

            SharedHorizontalFadeScroll(
                height: height,
                fadeWidth: fadeWidth,
                fill: fill,
                contentPadding: contentPadding,
                showsTrailingFade: effectiveOverflow,
                enablesHorizontalWheelScroll: enablesHorizontalWheelScroll,
                canRevealMore: canRevealMore,
                onOverflowChanged: { isOverflowing in
                    let current = measuredOverflow ?? estimatedOverflow
                    if current != isOverflowing {
                        measuredOverflow = isOverflowing
                    }
                },
                onScrollExpandRequested: {
                    let maxExtra = max(0, totalItemCount - initialVisibleCount)
                    guard extraVisibleCount < maxExtra else { return false }
                    extraVisibleCount = min(maxExtra, extraVisibleCount + 16)
                    return true
                },
                content: {
                    content(extraVisibleCount)
                }
            )
            .opacity(isBusy ? 0.68 : 1.0)
            .allowsHitTesting(!isBusy)
        }
    }
}

private struct ConditionalBlurModifier: ViewModifier {
    let isBlurred: Bool
    let radius: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if isBlurred {
            content.blur(radius: radius)
        } else {
            content
        }
    }
}

private struct GroupTagEditorNotificationObserver: View {
    let sourceId: String
    let onDismiss: () -> Void

    var body: some View {
        Color.clear
            .onReceive(NotificationCenter.default.publisher(for: .groupTagEditorRequested)) { notification in
                guard let activeSourceId = notification.userInfo?["sourceId"] as? String,
                      activeSourceId != sourceId else {
                    return
                }
                onDismiss()
            }
            .onReceive(NotificationCenter.default.publisher(for: .groupTagEditorDismissRequested)) { _ in
                onDismiss()
            }
    }
}

extension SharedGroupCard: Equatable {
    nonisolated static func == (lhs: SharedGroupCard, rhs: SharedGroupCard) -> Bool {
        lhs.card == rhs.card
            && lhs.theme == rhs.theme
            && lhs.accent == rhs.accent
            && lhs.displayMode == rhs.displayMode
            && lhs.clickPolicy == rhs.clickPolicy
            && lhs.skillsCollapsed == rhs.skillsCollapsed
            && lhs.isUpdating == rhs.isUpdating
            && lhs.isQueued == rhs.isQueued
            && lhs.canDelete == rhs.canDelete
            && lhs.actionButtonTitle == rhs.actionButtonTitle
            && lhs.actionButtonHelpText == rhs.actionButtonHelpText
            && lhs.actionButtonIcon == rhs.actionButtonIcon
            && lhs.isActionButtonDisabled == rhs.isActionButtonDisabled
            && lhs.secondaryHeaderActionTitle == rhs.secondaryHeaderActionTitle
            && lhs.selectionChecked == rhs.selectionChecked
            && lhs.isSelectionDisabled == rhs.isSelectionDisabled
            && lhs.isAgentsRowDisabled == rhs.isAgentsRowDisabled
            && lhs.embeddedSegmentFooter == rhs.embeddedSegmentFooter
            && lhs.groupTagItems == rhs.groupTagItems
            && lhs.groupTagSuggestions == rhs.groupTagSuggestions
            && lhs.canCreateGroupTag == rhs.canCreateGroupTag
            && lhs.canDeleteGroupTags == rhs.canDeleteGroupTags
            && lhs.recommendationBadgeItems == rhs.recommendationBadgeItems
            && lhs.recommendationDescription == rhs.recommendationDescription
            && lhs.headerMetaHelpText == rhs.headerMetaHelpText
            && lhs.localDiscoveryFooter == rhs.localDiscoveryFooter
            && lhs.statusBadgeDetail == rhs.statusBadgeDetail
            && lhs.handlerPresenceMask == rhs.handlerPresenceMask
    }
}
