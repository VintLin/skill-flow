import XCTest

@testable import SkillFlowDesktop

@MainActor
final class GroupCardScaleTests: XCTestCase {
    func testActionButtonFrameTrackingOnlyRunsAroundMenuInteraction() {
        XCTAssertFalse(GroupCardActionFrameTracking.shouldMeasure(isHovered: false, isMenuOpen: false))
        XCTAssertTrue(GroupCardActionFrameTracking.shouldMeasure(isHovered: true, isMenuOpen: false))
        XCTAssertTrue(GroupCardActionFrameTracking.shouldMeasure(isHovered: false, isMenuOpen: true))
    }

    func testDisplayModePresentationProfilesMatchAgreedVisibilityMatrix() {
        XCTAssertEqual(
            GroupCardDisplayMode.homeComfortable.presentationProfile,
            GroupCardDisplayMode.PresentationProfile(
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
        )
        XCTAssertEqual(
            GroupCardDisplayMode.homeCompact.presentationProfile,
            GroupCardDisplayMode.PresentationProfile(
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
        )
        XCTAssertEqual(
            GroupCardDisplayMode.menuComfortable.presentationProfile,
            GroupCardDisplayMode.PresentationProfile(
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
        )
        XCTAssertEqual(
            GroupCardDisplayMode.menuCompact.presentationProfile,
            GroupCardDisplayMode.PresentationProfile(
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
        )
        XCTAssertEqual(
            GroupCardDisplayMode.importSearch.presentationProfile,
            GroupCardDisplayMode.PresentationProfile(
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
        )
        XCTAssertEqual(
            GroupCardDisplayMode.importRecommendation.presentationProfile,
            GroupCardDisplayMode.PresentationProfile(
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
        )
        XCTAssertEqual(
            GroupCardDisplayMode.localDiscovery.presentationProfile,
            GroupCardDisplayMode.PresentationProfile(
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
        )
        XCTAssertTrue(GroupCardDisplayMode.localDiscovery.isLocalDiscovery)
        XCTAssertFalse(GroupCardDisplayMode.homeComfortable.isLocalDiscovery)
    }

    func testGroupCardTagMetricsStayAtCompactTwoThirdsSize() {
        XCTAssertEqual(GroupCardTagMetrics.pillHeight, 16)
        XCTAssertEqual(GroupCardTagMetrics.fontSize, 12)
        XCTAssertEqual(GroupCardTagMetrics.iconSize, 7)
        XCTAssertEqual(GroupCardTagMetrics.rowSpacing, 6)
        XCTAssertEqual(GroupCardTagMetrics.inputWidth, 48)
        XCTAssertEqual(GroupCardTagMetrics.horizontalPadding, 0)
    }

    func testCompactScaleKeepsAgentTargetsAtFullSize() {
        XCTAssertEqual(GroupCardScale.home.targetSize, 34)
        XCTAssertEqual(GroupCardScale.menu.targetSize, 34)
    }

    func testCompactScaleKeepsSkillsAndSelectionSwitchesAtFullSize() {
        XCTAssertEqual(GroupCardScale.home.chipHeight, 34)
        XCTAssertEqual(GroupCardScale.menu.chipHeight, 34)
        XCTAssertEqual(GroupCardScale.home.triStateWidth, 34)
        XCTAssertEqual(GroupCardScale.menu.triStateWidth, 34)
        XCTAssertEqual(GroupCardScale.home.triStateHeight, 34)
        XCTAssertEqual(GroupCardScale.menu.triStateHeight, 34)
    }

    func testCompactScaleExpandsTargetScrollerToAvoidIconClipping() {
        XCTAssertEqual(GroupCardScale.home.targetScrollerHeight, GroupCardScale.home.targetSize)
        XCTAssertEqual(GroupCardScale.menu.targetScrollerHeight, GroupCardScale.menu.targetSize)
        XCTAssertEqual(GroupCardScale.menu.targetScrollerHeight, GroupCardScale.menu.chipHeight)
    }

    func testHomeAndImportDoNotEnterMenuScalePath() {
        XCTAssertEqual(GroupCardScale.home.cardInset, 12)
        XCTAssertEqual(GroupCardScale.menu.cardInset, 9.6, accuracy: 0.001)
        XCTAssertGreaterThan(GroupCardScale.home.cardInset, GroupCardScale.menu.cardInset)
    }

    func testSummarySectionMovesBelowAgentsAndSkills() {
        XCTAssertEqual(
            SharedGroupCard.contentSectionOrder(
                showsSummary: true,
                displayMode: .homeComfortable,
                skillsCollapsed: false
            ),
            [.agents, .skills, .summary]
        )
        XCTAssertEqual(
            SharedGroupCard.contentSectionOrder(
                showsSummary: true,
                displayMode: .importRecommendation,
                skillsCollapsed: false
            ),
            [.agents, .skills, .summary]
        )
        XCTAssertEqual(
            SharedGroupCard.contentSectionOrder(
                showsSummary: true,
                displayMode: .menuCompact,
                skillsCollapsed: true
            ),
            [.agents, .summary]
        )
    }

    func testRecommendationSummaryTakesPriorityOverTagSummaryKinds() {
        XCTAssertEqual(
            SharedGroupCard.resolvedSummaryKind(
                hasEditableTags: true,
                hasReadOnlyTags: true,
                hasRecommendationSummary: true
            ),
            .recommendation
        )
        XCTAssertEqual(
            SharedGroupCard.resolvedSummaryKind(
                hasEditableTags: true,
                hasReadOnlyTags: true,
                hasRecommendationSummary: false
            ),
            .editableTags
        )
        XCTAssertEqual(
            SharedGroupCard.resolvedSummaryKind(
                hasEditableTags: false,
                hasReadOnlyTags: true,
                hasRecommendationSummary: false
            ),
            .readOnlyTags
        )
    }

    func testHomeDisplayModesReserveUniformGroupNoteSlotHeight() {
        XCTAssertTrue(SharedGroupCard.reservesGroupNoteSlot(displayMode: .homeComfortable))
        XCTAssertTrue(SharedGroupCard.reservesGroupNoteSlot(displayMode: .homeCompact))
        XCTAssertFalse(SharedGroupCard.reservesGroupNoteSlot(displayMode: .menuComfortable))
        XCTAssertFalse(SharedGroupCard.reservesGroupNoteSlot(displayMode: .menuCompact))
        XCTAssertFalse(SharedGroupCard.reservesGroupNoteSlot(displayMode: .importSearch))
        XCTAssertFalse(SharedGroupCard.reservesGroupNoteSlot(displayMode: .importRecommendation))
        XCTAssertFalse(SharedGroupCard.reservesGroupNoteSlot(displayMode: .localDiscovery))
        XCTAssertGreaterThanOrEqual(SharedGroupCard.groupNoteSlotHeight, 16)
    }

    func testAgentHandLayoutStacksAndFansCleanlyWithinAvailableWidth() {
        let single = AgentHandLayout.resolve(count: 1, chipSize: 34, availableHandWidth: 240)
        XCTAssertEqual(single.stackSpacing, 0)
        XCTAssertEqual(single.fanSpacing, 0)
        XCTAssertFalse(single.isOverflowing)

        // 5 agents fit easily both stacked (-10pt) and fully fanned (+4pt).
        let medium = AgentHandLayout.resolve(count: 5, chipSize: 34, availableHandWidth: 240)
        XCTAssertEqual(medium.stackSpacing, AgentHandLayout.defaultStackSpacing)
        XCTAssertEqual(medium.fanSpacing, AgentHandLayout.defaultFanSpacing)
        XCTAssertLessThan(medium.stackedWidth, medium.fannedWidth)
        XCTAssertLessThanOrEqual(medium.fannedWidth, 240)
        XCTAssertFalse(medium.isOverflowing)

        // 8 agents stay stacked at -10pt, and fan out to fit within available width without clipping.
        let dense = AgentHandLayout.resolve(count: 8, chipSize: 34, availableHandWidth: 240)
        XCTAssertEqual(dense.stackSpacing, AgentHandLayout.defaultStackSpacing)
        XCTAssertGreaterThan(dense.fanSpacing, dense.stackSpacing)
        XCTAssertLessThanOrEqual(dense.fannedWidth, 240)
        XCTAssertFalse(dense.isOverflowing)

        // 11 agents tighten stack spacing adaptively so they still fit without overflowing.
        let packed = AgentHandLayout.resolve(count: 11, chipSize: 34, availableHandWidth: 240)
        XCTAssertLessThan(packed.stackSpacing, AgentHandLayout.defaultStackSpacing)
        XCTAssertGreaterThanOrEqual(packed.stackSpacing, AgentHandLayout.minStackSpacing)
        XCTAssertFalse(packed.isOverflowing)

        // 16 agents exceed minStackSpacing and cleanly report overflow.
        let overflow = AgentHandLayout.resolve(count: 16, chipSize: 34, availableHandWidth: 240)
        XCTAssertEqual(overflow.stackSpacing, AgentHandLayout.minStackSpacing)
        XCTAssertTrue(overflow.isOverflowing)
    }

    func testHorizontalStripScrollMathHandlesTrackpadSwipesShiftWheelAndVerticalPassThrough() {
        // Vertical scroll passes straight through (returns nil).
        XCTAssertNil(
            HorizontalStripScrollMath.resolvedHorizontalDelta(
                scrollingDeltaX: 0,
                scrollingDeltaY: -18,
                hasPreciseScrollingDeltas: true,
                isShiftPressed: false
            )
        )
        XCTAssertNil(
            HorizontalStripScrollMath.resolvedHorizontalDelta(
                scrollingDeltaX: 4,
                scrollingDeltaY: 20,
                hasPreciseScrollingDeltas: true,
                isShiftPressed: false
            )
        )

        // Horizontal trackpad swipe left (negative deltaX) increases scroll offset within bounds.
        let swipeLeft = HorizontalStripScrollMath.resolvedHorizontalDelta(
            scrollingDeltaX: -24,
            scrollingDeltaY: -2,
            hasPreciseScrollingDeltas: true,
            isShiftPressed: false
        )
        XCTAssertEqual(swipeLeft, -24)
        let scrolled = HorizontalStripScrollMath.clampedOffset(
            current: 0,
            deltaX: swipeLeft ?? 0,
            contentWidth: 500,
            containerWidth: 300
        )
        XCTAssertEqual(scrolled, 24)

        // Clamps cleanly at maxOffset and at 0.
        XCTAssertEqual(
            HorizontalStripScrollMath.clampedOffset(current: 190, deltaX: -50, contentWidth: 500, containerWidth: 300),
            200
        )
        XCTAssertEqual(
            HorizontalStripScrollMath.clampedOffset(current: 10, deltaX: 50, contentWidth: 500, containerWidth: 300),
            0
        )

        // Shift + vertical mouse wheel maps to horizontal delta.
        let shiftWheel = HorizontalStripScrollMath.resolvedHorizontalDelta(
            scrollingDeltaX: 0,
            scrollingDeltaY: -2,
            hasPreciseScrollingDeltas: false,
            isShiftPressed: true
        )
        XCTAssertEqual(shiftWheel, -32)
    }

}
