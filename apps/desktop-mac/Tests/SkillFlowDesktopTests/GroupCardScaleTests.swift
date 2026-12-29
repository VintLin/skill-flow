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
        XCTAssertFalse(overflow.canFanOnHover)
        XCTAssertTrue(medium.canFanOnHover)
        XCTAssertTrue(dense.canFanOnHover)
    }

    func testHorizontalStripWheelEvaluationPreventsDiagonalHijackAndRedundantExpansion() {
        // Pure vertical scroll passes through and locks vertical axis.
        let vertical = HorizontalStripScrollMath.evaluateWheel(
            currentOffset: 0,
            contentWidth: 500,
            containerWidth: 300,
            canRevealMore: true,
            pendingExpansion: false,
            axisLock: .unlocked,
            scrollingDeltaX: 0,
            scrollingDeltaY: -20,
            hasPreciseScrollingDeltas: true,
            isShiftPressed: false,
            isGestureStart: true,
            isGestureComplete: false
        )
        XCTAssertFalse(vertical.shouldConsume)
        XCTAssertFalse(vertical.didMove)
        XCTAssertFalse(vertical.shouldRequestExpand)
        XCTAssertEqual(vertical.nextAxisLock, .vertical)

        // Diagonal scroll (|dx| = 9, |dy| = 10) over non-overflowing strip MUST pass through.
        let diagonalNonOverflow = HorizontalStripScrollMath.evaluateWheel(
            currentOffset: 0,
            contentWidth: 220,
            containerWidth: 300,
            canRevealMore: false,
            pendingExpansion: false,
            axisLock: .unlocked,
            scrollingDeltaX: -9,
            scrollingDeltaY: -10,
            hasPreciseScrollingDeltas: true,
            isShiftPressed: false,
            isGestureStart: true,
            isGestureComplete: false
        )
        XCTAssertFalse(diagonalNonOverflow.shouldConsume)
        XCTAssertFalse(diagonalNonOverflow.shouldRequestExpand)

        // Horizontal scroll at right end with all items loaded must NOT consume or request expansion.
        let atRightEndAllLoaded = HorizontalStripScrollMath.evaluateWheel(
            currentOffset: 200,
            contentWidth: 500,
            containerWidth: 300,
            canRevealMore: false,
            pendingExpansion: false,
            axisLock: .horizontal,
            scrollingDeltaX: -12,
            scrollingDeltaY: 0,
            hasPreciseScrollingDeltas: true,
            isShiftPressed: false,
            isGestureStart: false,
            isGestureComplete: false
        )
        XCTAssertFalse(atRightEndAllLoaded.didMove)
        XCTAssertFalse(atRightEndAllLoaded.shouldRequestExpand)
        XCTAssertFalse(atRightEndAllLoaded.shouldConsume)

        // Mid-strip horizontal scroll with all items loaded moves cleanly without requesting expansion.
        let midAllLoaded = HorizontalStripScrollMath.evaluateWheel(
            currentOffset: 0,
            contentWidth: 400,
            containerWidth: 300,
            canRevealMore: false,
            pendingExpansion: false,
            axisLock: .unlocked,
            scrollingDeltaX: -5,
            scrollingDeltaY: 0,
            hasPreciseScrollingDeltas: true,
            isShiftPressed: false,
            isGestureStart: true,
            isGestureComplete: false
        )
        XCTAssertTrue(midAllLoaded.didMove)
        XCTAssertEqual(midAllLoaded.nextOffset, 5)
        XCTAssertFalse(midAllLoaded.shouldRequestExpand)
        XCTAssertTrue(midAllLoaded.shouldConsume)

        // Near trailing edge with hidden items requests expansion once, then dedupes while pending.
        let nearEndExpand = HorizontalStripScrollMath.evaluateWheel(
            currentOffset: 80,
            contentWidth: 400,
            containerWidth: 300,
            canRevealMore: true,
            pendingExpansion: false,
            axisLock: .horizontal,
            scrollingDeltaX: -5,
            scrollingDeltaY: 0,
            hasPreciseScrollingDeltas: true,
            isShiftPressed: false,
            isGestureStart: false,
            isGestureComplete: false
        )
        XCTAssertTrue(nearEndExpand.shouldRequestExpand)
        XCTAssertTrue(nearEndExpand.shouldConsume)

        let nearEndDeduped = HorizontalStripScrollMath.evaluateWheel(
            currentOffset: 85,
            contentWidth: 400,
            containerWidth: 300,
            canRevealMore: true,
            pendingExpansion: true,
            axisLock: .horizontal,
            scrollingDeltaX: -5,
            scrollingDeltaY: 0,
            hasPreciseScrollingDeltas: true,
            isShiftPressed: false,
            isGestureStart: false,
            isGestureComplete: false
        )
        XCTAssertFalse(nearEndDeduped.shouldRequestExpand)
        XCTAssertTrue(nearEndDeduped.didMove)
        XCTAssertTrue(nearEndDeduped.shouldConsume)

        // Locked vertical gesture ignores subsequent horizontal jitter until gesture ends.
        let verticalMomentumJitter = HorizontalStripScrollMath.evaluateWheel(
            currentOffset: 0,
            contentWidth: 500,
            containerWidth: 300,
            canRevealMore: true,
            pendingExpansion: false,
            axisLock: .vertical,
            scrollingDeltaX: -15,
            scrollingDeltaY: -2,
            hasPreciseScrollingDeltas: true,
            isShiftPressed: false,
            hasGesturePhase: true,
            isGestureStart: false,
            isGestureComplete: true
        )
        XCTAssertFalse(verticalMomentumJitter.shouldConsume)
        XCTAssertEqual(verticalMomentumJitter.nextAxisLock, .unlocked)

        // Phaseless precise wheel events must never persist an axis lock across independent events.
        let phaselessVertical = HorizontalStripScrollMath.evaluateWheel(
            currentOffset: 0,
            contentWidth: 500,
            containerWidth: 300,
            canRevealMore: true,
            pendingExpansion: false,
            axisLock: .unlocked,
            scrollingDeltaX: 0,
            scrollingDeltaY: -12,
            hasPreciseScrollingDeltas: true,
            isShiftPressed: false,
            hasGesturePhase: false,
            isGestureStart: false,
            isGestureComplete: false
        )
        XCTAssertEqual(phaselessVertical.nextAxisLock, .unlocked)

        let phaselessHorizontalAfterVertical = HorizontalStripScrollMath.evaluateWheel(
            currentOffset: 0,
            contentWidth: 500,
            containerWidth: 300,
            canRevealMore: false,
            pendingExpansion: false,
            axisLock: phaselessVertical.nextAxisLock,
            scrollingDeltaX: -10,
            scrollingDeltaY: 0,
            hasPreciseScrollingDeltas: true,
            isShiftPressed: false,
            hasGesturePhase: false,
            isGestureStart: false,
            isGestureComplete: false
        )
        XCTAssertTrue(phaselessHorizontalAfterVertical.didMove)
        XCTAssertTrue(phaselessHorizontalAfterVertical.shouldConsume)
        XCTAssertEqual(phaselessHorizontalAfterVertical.nextAxisLock, .unlocked)

        // Shift+wheel must not stick horizontal lock for a following normal vertical scroll.
        let shiftHorizontal = HorizontalStripScrollMath.evaluateWheel(
            currentOffset: 0,
            contentWidth: 500,
            containerWidth: 300,
            canRevealMore: false,
            pendingExpansion: false,
            axisLock: .unlocked,
            scrollingDeltaX: 0,
            scrollingDeltaY: -2,
            hasPreciseScrollingDeltas: false,
            isShiftPressed: true,
            hasGesturePhase: true,
            isGestureStart: false,
            isGestureComplete: false
        )
        XCTAssertTrue(shiftHorizontal.didMove)
        XCTAssertEqual(shiftHorizontal.nextAxisLock, .unlocked)

        let normalVerticalAfterShift = HorizontalStripScrollMath.evaluateWheel(
            currentOffset: shiftHorizontal.nextOffset,
            contentWidth: 500,
            containerWidth: 300,
            canRevealMore: false,
            pendingExpansion: false,
            axisLock: shiftHorizontal.nextAxisLock,
            scrollingDeltaX: -1,
            scrollingDeltaY: -10,
            hasPreciseScrollingDeltas: true,
            isShiftPressed: false,
            hasGesturePhase: true,
            isGestureStart: false,
            isGestureComplete: false
        )
        XCTAssertFalse(normalVerticalAfterShift.shouldConsume)
    }

    @MainActor
    func testHomeScrollInteractionGateResumesPendingHoverWhenScrollingStops() {
        let gate = HomeScrollInteractionGate()
        let token = UUID()
        var resumedCount = 0

        gate.setScrolling(true)
        gate.registerPendingHoverResume(token: token) {
            resumedCount += 1
        }
        XCTAssertEqual(resumedCount, 0)

        gate.setScrolling(false)
        XCTAssertEqual(resumedCount, 1)

        // Cleared handler must not fire on subsequent idle transition.
        let clearedToken = UUID()
        gate.setScrolling(true)
        gate.registerPendingHoverResume(token: clearedToken) {
            resumedCount += 10
        }
        gate.clearPendingHoverResume(token: clearedToken)
        gate.setScrolling(false)
        XCTAssertEqual(resumedCount, 1)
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
