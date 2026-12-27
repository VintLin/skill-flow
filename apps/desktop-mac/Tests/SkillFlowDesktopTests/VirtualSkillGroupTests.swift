import Foundation
import XCTest
@testable import SkillFlowDesktop

@MainActor
final class VirtualSkillGroupTests: XCTestCase {
    // MARK: - BridgePayloadDecoder

    func testDecodeVirtualGroupCatalogPreservesNullLeafOwnersAndLegacyCollections() {
        let raw: [String: Any] = [
            "virtualGroups": [
                [
                    "id": "vg_1",
                    "displayName": "Frontend Stack",
                    "createdAt": "2026-04-01T00:00:00Z",
                    "updatedAt": "2026-04-02T00:00:00Z",
                ],
            ],
            "sources": [
                [
                    "sourceId": "src-react",
                    "displayName": "React Pack",
                    "kind": "git",
                    "locator": "https://github.com/acme/react-skills",
                    "isHiddenInHome": true,
                    "totalLeafCount": 2,
                    "assignedLeafCount": 1,
                    "eligible": true,
                    "rule": [
                        "defaultGroupId": "vg_1",
                        "leafOwners": [
                            "skills/excluded": NSNull(),
                            "skills/included": "vg_1",
                        ],
                    ],
                    "leafs": [
                        [
                            "id": "src-react::included",
                            "sourceId": "src-react",
                            "linkName": "included",
                            "name": "Included Skill",
                            "title": "Included Skill",
                            "description": "In virtual group",
                            "relativePath": "skills/included",
                            "ownerGroupId": "vg_1",
                        ],
                        [
                            "id": "src-react::excluded",
                            "sourceId": "src-react",
                            "linkName": "excluded",
                            "name": "Excluded Skill",
                            "title": "Excluded Skill",
                            "description": "Returned to origin",
                            "relativePath": "skills/excluded",
                            "ownerGroupId": NSNull(),
                        ],
                    ],
                ],
            ],
            "legacyCollections": [
                [
                    "id": "col_old",
                    "displayName": "Old Frozen Bundle",
                    "hiddenSourceIds": ["src-old"],
                    "members": [
                        ["origin": ["sourceId": "src-old"], "snapshot": ["leafId": "col_old::a"]],
                        ["origin": ["sourceId": "src-old"], "snapshot": ["leafId": "col_old::b"]],
                    ],
                ],
            ],
        ]

        let catalog = BridgePayloadDecoder.virtualGroupCatalog(from: raw)
        XCTAssertNotNil(catalog)
        XCTAssertEqual(catalog?.virtualGroups.count, 1)
        XCTAssertEqual(catalog?.virtualGroups.first?.id, "vg_1")
        XCTAssertEqual(catalog?.sources.count, 1)
        XCTAssertEqual(catalog?.sources.first?.isHiddenInHome, true)
        XCTAssertEqual(catalog?.sources.first?.rule?.defaultGroupId, "vg_1")
        XCTAssertTrue(catalog?.sources.first?.rule?.leafOwners.keys.contains("skills/excluded") == true)
        XCTAssertNil(catalog?.sources.first?.rule?.leafOwners["skills/excluded"] ?? "unexpected")
        XCTAssertEqual(catalog?.sources.first?.leafs.first?.ownerGroupId, "vg_1")
        XCTAssertNil(catalog?.sources.first?.leafs.last?.ownerGroupId)
        XCTAssertEqual(catalog?.legacyCollections.count, 1)
        XCTAssertEqual(catalog?.legacyCollections.first?.memberCount, 2)
    }

    func testDecodeLegacyCollectionUpgradePreviewAndResult() {
        let previewRaw: [String: Any] = [
            "collectionId": "col_1",
            "displayName": "Legacy Pack",
            "collectionKind": "merge",
            "liveReferenceCount": 1,
            "localCopyCount": 1,
            "members": [
                [
                    "snapshotLeafId": "col_1::a",
                    "sourceId": "src-a",
                    "relativePath": "skills/a",
                    "action": "live-reference",
                    "leafId": "src-a::a",
                ],
                [
                    "snapshotLeafId": "col_1::b",
                    "sourceId": "src-missing",
                    "relativePath": "skills/b",
                    "action": "local-copy",
                ],
            ],
        ]

        let preview = BridgePayloadDecoder.legacyCollectionUpgradePreview(from: previewRaw)
        XCTAssertEqual(preview?.collectionId, "col_1")
        XCTAssertEqual(preview?.collectionKind, "merge")
        XCTAssertEqual(preview?.liveReferenceCount, 1)
        XCTAssertEqual(preview?.localCopyCount, 1)
        XCTAssertEqual(preview?.members.count, 2)
        XCTAssertEqual(preview?.members.first?.isLiveReference, true)
        XCTAssertEqual(preview?.members.last?.isLiveReference, false)

        let resultRaw: [String: Any] = [
            "group": [
                "id": "vg_upgraded",
                "displayName": "Legacy Pack",
                "createdAt": "2026-04-03T00:00:00Z",
                "updatedAt": "2026-04-03T00:00:00Z",
            ],
            "recoveredSourceIds": ["recovered-123"],
        ]
        let result = BridgePayloadDecoder.legacyCollectionUpgradeResult(from: resultRaw)
        XCTAssertEqual(result?.group.id, "vg_upgraded")
        XCTAssertEqual(result?.recoveredSourceIds, ["recovered-123"])
    }

    // MARK: - Organizer Draft Logic

    func testOrganizerDraftWholeSourceExclusionEmitsExplicitOriginLeafRefs() {
        let source = VirtualGroupCatalogSource(
            sourceId: "src-big",
            displayName: "Big Pack",
            kind: "git",
            locator: "https://github.com/acme/big-pack",
            localMode: nil,
            availability: "available",
            checkoutPath: "/tmp/big-pack",
            isHiddenInHome: false,
            totalLeafCount: 2,
            assignedLeafCount: 0,
            eligible: true,
            leafs: [
                VirtualGroupCatalogLeaf(
                    id: "src-big::keep",
                    sourceId: "src-big",
                    linkName: "keep",
                    name: "Keep",
                    title: "Keep",
                    description: "",
                    relativePath: "skills/keep",
                    ownerGroupId: nil
                ),
                VirtualGroupCatalogLeaf(
                    id: "src-big::return",
                    sourceId: "src-big",
                    linkName: "return",
                    name: "Return",
                    title: "Return",
                    description: "",
                    relativePath: "skills/return",
                    ownerGroupId: nil
                ),
            ],
            rule: nil
        )
        let catalog = VirtualGroupCatalogPayload(virtualGroups: [], sources: [source], legacyCollections: [])

        var draft = VirtualGroupOrganizerDraft.emptyNew()
        draft.displayName = "Curated"
        draft.toggleWholeSource(source)
        XCTAssertTrue(draft.isWholeSourceSelected("src-big"))
        XCTAssertEqual(draft.selectedMembers(in: catalog).count, 2)

        // Uncheck one skill under whole-source rule -> must emit explicitOriginLeafRefs
        draft.toggleLeaf(source.leafs[1], in: source)
        XCTAssertEqual(draft.selectedMembers(in: catalog).map(\.leaf.id), ["src-big::keep"])
        XCTAssertTrue(draft.canSave(in: catalog))

        let input = draft.buildUpsertInput(in: catalog)
        XCTAssertEqual(input.displayName, "Curated")
        XCTAssertEqual(input.wholeSourceIds, ["src-big"])
        XCTAssertEqual(input.explicitOriginLeafRefs?.count, 1)
        XCTAssertEqual(input.explicitOriginLeafRefs?.first?.relativePath, "skills/return")
        XCTAssertEqual(input.leafRefs, [])
    }

    func testOrganizerDraftRecheckingExcludedWholeSourceLeafAndPreservingMissingExplicitLeaf() {
        let group = VirtualGroupRecordPayload(
            id: "vg_edit",
            displayName: "My Group",
            createdAt: "2026-04-01T00:00:00Z",
            updatedAt: "2026-04-01T00:00:00Z"
        )
        let wholeSource = VirtualGroupCatalogSource(
            sourceId: "src-whole",
            displayName: "Whole Source",
            kind: "git",
            locator: "https://github.com/acme/whole",
            localMode: nil,
            availability: "available",
            checkoutPath: "/tmp/whole",
            isHiddenInHome: false,
            totalLeafCount: 2,
            assignedLeafCount: 1,
            eligible: true,
            leafs: [
                VirtualGroupCatalogLeaf(
                    id: "src-whole::a",
                    sourceId: "src-whole",
                    linkName: "a",
                    name: "A",
                    title: "A",
                    description: "",
                    relativePath: "skills/a",
                    ownerGroupId: "vg_edit"
                ),
                VirtualGroupCatalogLeaf(
                    id: "src-whole::b",
                    sourceId: "src-whole",
                    linkName: "b",
                    name: "B",
                    title: "B",
                    description: "",
                    relativePath: "skills/b",
                    ownerGroupId: nil
                ),
            ],
            rule: VirtualGroupOwnershipRulePayload(
                defaultGroupId: "vg_edit",
                leafOwners: ["skills/b": nil]
            )
        )
        let explicitSource = VirtualGroupCatalogSource(
            sourceId: "src-exp",
            displayName: "Explicit Source",
            kind: "git",
            locator: "https://github.com/acme/exp",
            localMode: nil,
            availability: "available",
            checkoutPath: "/tmp/exp",
            isHiddenInHome: false,
            totalLeafCount: 1,
            assignedLeafCount: 1,
            eligible: true,
            leafs: [
                VirtualGroupCatalogLeaf(
                    id: "src-exp::present",
                    sourceId: "src-exp",
                    linkName: "present",
                    name: "Present",
                    title: "Present",
                    description: "",
                    relativePath: "skills/present",
                    ownerGroupId: "vg_edit"
                ),
            ],
            rule: VirtualGroupOwnershipRulePayload(
                defaultGroupId: nil,
                leafOwners: [
                    "skills/present": "vg_edit",
                    "skills/temporarily-missing": "vg_edit",
                ]
            )
        )
        let catalog = VirtualGroupCatalogPayload(
            virtualGroups: [group],
            sources: [wholeSource, explicitSource],
            legacyCollections: []
        )

        var draft = VirtualGroupOrganizerDraft.from(group: group, catalog: catalog)
        XCTAssertTrue(draft.excludedOriginLeafKeys.contains(.init(sourceId: "src-whole", relativePath: "skills/b")))
        XCTAssertTrue(draft.preservedMissingLeafKeys.contains(.init(sourceId: "src-exp", relativePath: "skills/temporarily-missing")))

        // Re-check previously excluded whole-source leaf and rename group
        draft.toggleLeaf(wholeSource.leafs[1], in: wholeSource)
        draft.displayName = "My Renamed Group"

        let input = draft.buildUpsertInput(in: catalog)
        XCTAssertEqual(input.displayName, "My Renamed Group")
        XCTAssertEqual(input.wholeSourceIds, ["src-whole"])
        XCTAssertNil(input.explicitOriginLeafRefs)
        let leafRefs = input.leafRefs ?? []
        XCTAssertTrue(leafRefs.contains { $0.sourceId == "src-whole" && $0.relativePath == "skills/b" })
        XCTAssertTrue(leafRefs.contains { $0.sourceId == "src-exp" && $0.relativePath == "skills/present" })
        XCTAssertTrue(leafRefs.contains { $0.sourceId == "src-exp" && $0.relativePath == "skills/temporarily-missing" })
    }

    func testOrganizerDraftGeneratesIncrementalUntitledGroupNames() {
        XCTAssertEqual(
            VirtualGroupOrganizerDraft.nextUntitledGroupName(existingNames: [], baseName: "未命名组合"),
            "未命名组合"
        )
        XCTAssertEqual(
            VirtualGroupOrganizerDraft.nextUntitledGroupName(existingNames: ["未命名组合"], baseName: "未命名组合"),
            "未命名组合 2"
        )
        XCTAssertEqual(
            VirtualGroupOrganizerDraft.nextUntitledGroupName(
                existingNames: ["Untitled Group", "untitled group 2", "Other"],
                baseName: "Untitled Group"
            ),
            "Untitled Group 3"
        )
        var emptyDraft = VirtualGroupOrganizerDraft(groupId: "vg_new", displayName: "未命名组合")
        XCTAssertTrue(emptyDraft.canSave(in: VirtualGroupCatalogPayload(virtualGroups: [], sources: [], legacyCollections: [])))
        emptyDraft.displayName = "   "
        XCTAssertFalse(emptyDraft.canSave(in: VirtualGroupCatalogPayload(virtualGroups: [], sources: [], legacyCollections: [])))
    }

    func testPartialTargetClickOnlyMutatesClickedTargetAndPreservesOtherPartialTargets() async {
        let query = DualPartialTargetQueryStub()
        let command = VirtualGroupCommandStub()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )

        await model.bootstrap()

        guard let beforeCard = model.groupCards.first(where: { $0.id == "vg_dual" }) else {
            return XCTFail("Expected vg_dual card")
        }
        XCTAssertEqual(beforeCard.targets.first(where: { $0.id == "claude-code" })?.selectionState, .partial)
        XCTAssertEqual(beforeCard.targets.first(where: { $0.id == "codex" })?.selectionState, .partial)
        XCTAssertEqual(beforeCard.targets.first(where: { $0.id == "cursor" })?.selectionState, TargetSelectionTriState.none)

        // Click claude-code -> turns claude-code to all while keeping codex strictly partial
        await model.setTargetEnabled("claude-code", enabled: true, sourceId: "vg_dual", expectedCurrentEnabled: false)
        XCTAssertEqual(command.applyCalls.count, 1)
        let firstCall = command.applyCalls[0]
        XCTAssertEqual(firstCall.enabledTargetsByLeafId?["src-a::1"], ["claude-code"])
        // Leaf 2 has both claude-code and codex (matches union -> compacted out or explicitly both)
        XCTAssertTrue(firstCall.enabledTargets.contains("claude-code"))
        XCTAssertTrue(firstCall.enabledTargets.contains("codex"))

        let afterFirst = model.groupCards.first(where: { $0.id == "vg_dual" })
        XCTAssertEqual(afterFirst?.targets.first(where: { $0.id == "claude-code" })?.selectionState, .all)
        XCTAssertEqual(afterFirst?.targets.first(where: { $0.id == "codex" })?.selectionState, .partial)

        // Click third target cursor -> turns cursor to all while STILL keeping codex strictly partial
        await model.setTargetEnabled("cursor", enabled: true, sourceId: "vg_dual", expectedCurrentEnabled: false)
        XCTAssertEqual(command.applyCalls.count, 2)
        let secondCall = command.applyCalls[1]
        XCTAssertEqual(secondCall.enabledTargetsByLeafId?["src-a::1"], ["claude-code", "cursor"])

        let afterSecond = model.groupCards.first(where: { $0.id == "vg_dual" })
        XCTAssertEqual(afterSecond?.targets.first(where: { $0.id == "claude-code" })?.selectionState, .all)
        XCTAssertEqual(afterSecond?.targets.first(where: { $0.id == "codex" })?.selectionState, .partial)
        XCTAssertEqual(afterSecond?.targets.first(where: { $0.id == "cursor" })?.selectionState, .all)
    }

    func testProjectScopeUsesProjectDraftTriStateIndependentlyOfGlobalSummary() async {
        let query = DualPartialTargetQueryStub(includeProjectScope: true)
        let command = VirtualGroupCommandStub()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )

        await model.bootstrap()

        // Global has cursor = all; Project has cursor = partial (only on src-a::1)
        guard let projectCard = model.groupCards.first(where: { $0.id == "vg_dual" }) else {
            return XCTFail("Expected vg_dual card in project scope")
        }
        XCTAssertEqual(model.selectedProjectScope, .project("proj_1"))
        XCTAssertEqual(projectCard.targets.first(where: { $0.id == "cursor" })?.selectionState, .partial)

        // Clicking partial cursor in Project scope must turn it ON (all) for project, not OFF
        await model.setTargetEnabled("cursor", enabled: true, sourceId: "vg_dual", expectedCurrentEnabled: false)
        XCTAssertEqual(command.applyCalls.count, 1)
        XCTAssertEqual(command.applyCalls.first?.scope, .project("proj_1"))
        XCTAssertEqual(command.applyCalls.first?.enabledTargets, ["cursor"])
        XCTAssertNil(command.applyCalls.first?.enabledTargetsByLeafId)

        let afterCard = model.groupCards.first(where: { $0.id == "vg_dual" })
        XCTAssertEqual(afterCard?.targets.first(where: { $0.id == "cursor" })?.selectionState, .all)
    }

    // MARK: - Tri-state Agent, Home Filter & Virtual Group Commands

    func testVirtualGroupCardTriStateAgentAndPartialClickForcesApply() async {
        let query = VirtualGroupQueryStub()
        let command = VirtualGroupCommandStub()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )

        await model.bootstrap()

        let cards = model.groupCards
        guard let vgCard = cards.first(where: { $0.id == "vg_core" }) else {
            return XCTFail("Expected virtual group card vg_core")
        }
        XCTAssertTrue(vgCard.isVirtualGroup)
        XCTAssertFalse(vgCard.canJoinVirtualGroup)
        XCTAssertEqual(vgCard.virtualGroupMeta?.memberSourceCount, 2)
        XCTAssertEqual(vgCard.targetSelection, .partial)

        let claudeTarget = vgCard.targets.first(where: { $0.id == "claude-code" })
        let codexTarget = vgCard.targets.first(where: { $0.id == "codex" })
        XCTAssertEqual(claudeTarget?.selectionState, .partial)
        XCTAssertEqual(codexTarget?.selectionState, .all)

        // Sidebar "collection" filter matches both virtual-group and legacy collection
        XCTAssertTrue(MainViewModel.isCollectionHomeSource(vgCard))
        if let legacyCard = cards.first(where: { $0.id == "col_legacy" }) {
            XCTAssertTrue(legacyCard.isLegacyFrozenCollection)
            XCTAssertTrue(MainViewModel.isCollectionHomeSource(legacyCard))
        } else {
            XCTFail("Expected legacy frozen collection card col_legacy")
        }

        if let originCard = cards.first(where: { $0.id == "src-origin" }) {
            XCTAssertEqual(originCard.movedOutLeafCount, 1)
            XCTAssertEqual(originCard.movedOutGroups.first?.groupId, "vg_core")
            XCTAssertTrue(originCard.canJoinVirtualGroup)
        } else {
            XCTFail("Expected origin source card src-origin")
        }

        // Clicking partial target with enabled=true must force apply to unify ON
        await model.setTargetEnabled("claude-code", enabled: true, sourceId: "vg_core", expectedCurrentEnabled: false)
        XCTAssertEqual(command.applyCalls.count, 1)
        XCTAssertEqual(command.applyCalls.first?.sourceId, "vg_core")
        XCTAssertTrue(command.applyCalls.first?.enabledTargets.contains("claude-code") == true)

        let refreshedCard = model.groupCards.first(where: { $0.id == "vg_core" })
        XCTAssertEqual(refreshedCard?.targets.first(where: { $0.id == "claude-code" })?.selectionState, .all)
    }

    func testVirtualGroupMutationsAndUpgradePlumbing() async {
        let query = VirtualGroupQueryStub()
        let command = VirtualGroupCommandStub()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )

        let catalog = await model.loadVirtualGroupCatalog()
        XCTAssertEqual(catalog?.virtualGroups.count, 1)
        XCTAssertEqual(catalog?.legacyCollections.count, 1)

        let created = await model.upsertVirtualGroup(
            VirtualGroupUpsertInput(displayName: "New Group", wholeSourceIds: ["src-origin"])
        )
        XCTAssertEqual(created?.id, "vg_created")
        XCTAssertEqual(command.upsertInputs.count, 1)

        let assigned = await model.assignSourceToVirtualGroup(groupId: "vg_core", sourceId: "src-origin")
        XCTAssertTrue(assigned)
        XCTAssertEqual(command.assignCalls.count, 1)

        let preview = await model.previewLegacyCollectionUpgrade(collectionId: "col_legacy")
        XCTAssertEqual(preview?.liveReferenceCount, 1)
        XCTAssertEqual(preview?.localCopyCount, 1)

        let upgraded = await model.upgradeLegacyCollection(collectionId: "col_legacy")
        XCTAssertEqual(upgraded?.group.id, "vg_upgraded")
        XCTAssertEqual(command.upgradeCollectionIds, ["col_legacy"])

        let dissolved = await model.dissolveVirtualGroup(groupId: "vg_core")
        XCTAssertTrue(dissolved)
        XCTAssertEqual(command.dissolveGroupIds, ["vg_core"])
    }

    func testNavigatorRoutesToVirtualGroupOrganizer() {
        let state = DesktopAppState()
        let navigator = DesktopNavigator(appState: state)
        navigator.showVirtualGroupOrganizer(selectedGroupId: "vg_core")
        XCTAssertEqual(navigator.currentRoute, .virtualGroupOrganizer(selectedGroupId: "vg_core"))
        XCTAssertEqual(state.view.currentRoute, .virtualGroupOrganizer(selectedGroupId: "vg_core"))
        XCTAssertTrue(MainView.topBarShowsSearch(for: .virtualGroupOrganizer(selectedGroupId: nil)))
    }

    // MARK: - Localization Completeness

    func testVirtualGroupLocalizationKeysExistInAllThreeLocales() {
        let keys = [
            "virtual_group.badge",
            "virtual_group.legacy.badge",
            "virtual_group.card.subtitle",
            "virtual_group.card.moved_out_hint",
            "virtual_group.agent.partial_tooltip",
            "virtual_group.action.edit_members",
            "virtual_group.action.update_linked_sources",
            "virtual_group.action.dissolve",
            "virtual_group.action.dissolve_ellipsis",
            "virtual_group.action.add_to_group",
            "virtual_group.action.upgrade_legacy",
            "virtual_group.dissolve.confirm.title",
            "virtual_group.dissolve.confirm.message",
            "virtual_group.add_dialog.title",
            "virtual_group.add_dialog.subtitle",
            "virtual_group.add_dialog.empty",
            "virtual_group.add_dialog.new_group",
            "virtual_group.organizer.title",
            "virtual_group.organizer.search_placeholder",
            "virtual_group.organizer.new_group",
            "virtual_group.organizer.my_groups",
            "virtual_group.organizer.empty_groups",
            "virtual_group.organizer.legacy_section",
            "virtual_group.organizer.name_placeholder",
            "virtual_group.organizer.member_count",
            "virtual_group.organizer.open_detail",
            "virtual_group.organizer.promise",
            "virtual_group.organizer.create_action",
            "virtual_group.organizer.save_action",
            "virtual_group.organizer.pool_title",
            "virtual_group.organizer.only_ungrouped",
            "virtual_group.organizer.include_exceptions",
            "virtual_group.organizer.pool_empty",
            "virtual_group.organizer.hidden_in_home",
            "virtual_group.organizer.whole_source_rule",
            "virtual_group.organizer.return_to_origin",
            "virtual_group.organizer.in_other_group",
            "virtual_group.organizer.selected_title",
            "virtual_group.organizer.selected_empty_title",
            "virtual_group.organizer.selected_empty_subtitle",
            "virtual_group.organizer.whole_source_badge",
            "virtual_group.organizer.remove_member_help",
            "virtual_group.upgrade.subtitle",
            "virtual_group.upgrade.loading_preview",
            "virtual_group.upgrade.live_reference_title",
            "virtual_group.upgrade.local_copy_title",
            "virtual_group.upgrade.member.live",
            "virtual_group.upgrade.member.local_copy",
            "virtual_group.upgrade.preview_empty",
            "virtual_group.upgrade.safety_note",
            "virtual_group.upgrade.confirm_action",
            "virtual_group.detail.edit_members",
            "virtual_group.detail.moved_out_banner",
            "virtual_group.detail.linked_sources",
            "virtual_group.detail.linked_sources_empty",
            "virtual_group.detail.whole_source_included",
            "virtual_group.detail.linked_source_count",
            "virtual_group.linked_source.open_repo",
            "virtual_group.linked_source.uninstall.confirm_title",
            "virtual_group.linked_source.uninstall.confirm_message",
            "toast.virtual_group.load_failed",
            "toast.virtual_group.created",
            "toast.virtual_group.saved",
            "toast.virtual_group.save_failed",
            "toast.virtual_group.assigned",
            "toast.virtual_group.dissolved",
            "toast.virtual_group.dissolve_failed",
            "toast.virtual_group.upgrade_preview_failed",
            "toast.virtual_group.upgraded",
            "toast.virtual_group.upgrade_failed",
            "virtual_group.organizer.default_name",
            "virtual_group.organizer.empty_state_title",
            "virtual_group.organizer.empty_state_subtitle",
            "virtual_group.organizer.autosave_saving",
            "virtual_group.organizer.autosave_saved",
            "virtual_group.organizer.autosave_moved_from",
            "virtual_group.organizer.autosave_failed",
            "virtual_group.organizer.retry_save",
            "virtual_group.organizer.delete_empty",
            "virtual_group.organizer.rename",
            "virtual_group.organizer.in_other_group_hint",
        ]

        let locales = [
            Locale(identifier: "en"),
            Locale(identifier: "zh-Hans"),
            Locale(identifier: "ja"),
        ]
        for locale in locales {
            for key in keys {
                let resolved = L10n.string(key, locale: locale)
                XCTAssertNotEqual(resolved, key, "Missing localization for '\(key)' in '\(locale.identifier)'")
                XCTAssertFalse(resolved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            // Verify multi-argument format strings do not crash
            let uninstallMsg = L10n.string(
                "virtual_group.linked_source.uninstall.confirm_message",
                locale: locale,
                arguments: ["React Pack", "Frontend", 3]
            )
            XCTAssertTrue(uninstallMsg.contains("React Pack"))
            XCTAssertTrue(uninstallMsg.contains("Frontend"))
            XCTAssertTrue(uninstallMsg.contains("3"))
        }
    }
}

// MARK: - Test Stubs

private final class VirtualGroupQueryStub: DesktopQueryTransporting, @unchecked Sendable {
    func bootstrap() async throws -> BridgeResponse {
        BridgeResponse(
            protocolVersion: "1.0",
            requestId: "boot",
            command: .bootstrap,
            ok: true,
            data: AnyCodable(workspacePayload()),
            warnings: [],
            errors: []
        )
    }

    func list() async throws -> BridgeResponse {
        BridgeResponse(
            protocolVersion: "1.0",
            requestId: "list",
            command: .list,
            ok: true,
            data: AnyCodable(workspacePayload()),
            warnings: [],
            errors: []
        )
    }

    func virtualGroupCatalog() async throws -> BridgeResponse {
        BridgeResponse(
            protocolVersion: "1.0",
            requestId: "cat",
            command: .virtualGroupCatalog,
            ok: true,
            data: AnyCodable([
                "virtualGroups": [
                    [
                        "id": "vg_core",
                        "displayName": "Core Stack",
                        "createdAt": "2026-04-01T00:00:00Z",
                        "updatedAt": "2026-04-01T00:00:00Z",
                    ],
                ],
                "sources": [
                    [
                        "sourceId": "src-origin",
                        "displayName": "Origin Pack",
                        "kind": "git",
                        "locator": "https://github.com/acme/origin",
                        "isHiddenInHome": false,
                        "totalLeafCount": 2,
                        "assignedLeafCount": 1,
                        "eligible": true,
                        "leafs": [
                            [
                                "id": "src-origin::a",
                                "sourceId": "src-origin",
                                "linkName": "a",
                                "name": "Skill A",
                                "relativePath": "a",
                                "ownerGroupId": "vg_core",
                            ],
                            [
                                "id": "src-origin::b",
                                "sourceId": "src-origin",
                                "linkName": "b",
                                "name": "Skill B",
                                "relativePath": "b",
                                "ownerGroupId": NSNull(),
                            ],
                        ],
                    ],
                ],
                "legacyCollections": [
                    [
                        "id": "col_legacy",
                        "displayName": "Legacy Pack",
                        "hiddenSourceIds": [],
                        "members": [["origin": ["sourceId": "src-origin"], "snapshot": ["leafId": "col_legacy::a"]]],
                    ],
                ],
            ]),
            warnings: [],
            errors: []
        )
    }

    func previewLegacyCollectionUpgrade(collectionId: String) async throws -> BridgeResponse {
        BridgeResponse(
            protocolVersion: "1.0",
            requestId: "prev",
            command: .previewLegacyCollectionUpgrade,
            ok: true,
            data: AnyCodable([
                "collectionId": collectionId,
                "displayName": "Legacy Pack",
                "collectionKind": "create",
                "liveReferenceCount": 1,
                "localCopyCount": 1,
                "members": [
                    [
                        "snapshotLeafId": "col_legacy::a",
                        "sourceId": "src-origin",
                        "relativePath": "a",
                        "action": "live-reference",
                        "leafId": "src-origin::a",
                    ],
                    [
                        "snapshotLeafId": "col_legacy::b",
                        "sourceId": "src-gone",
                        "relativePath": "b",
                        "action": "local-copy",
                    ],
                ],
            ]),
            warnings: [],
            errors: []
        )
    }

    private func workspacePayload() -> [String: Any] {
        [
            "availableTargets": ["claude-code", "codex"],
            "summaries": [
                [
                    "source": [
                        "id": "vg_core",
                        "kind": "virtual-group",
                        "displayName": "Core Stack",
                        "originalDisplayName": "Core Stack",
                        "locator": "virtual-group:vg_core",
                        "selectionMode": "all",
                    ],
                    "leafs": [
                        ["id": "src-origin::a", "sourceId": "src-origin", "linkName": "a", "name": "Skill A", "description": ""],
                        ["id": "src-other::x", "sourceId": "src-other", "linkName": "x", "name": "Skill X", "description": ""],
                    ],
                    "bindings": [
                        "selectedLeafIds": ["src-origin::a", "src-other::x"],
                        "targets": [
                            "claude-code": ["enabled": true, "selectionState": "partial", "leafIds": ["src-origin::a"]],
                            "codex": ["enabled": true, "selectionState": "all", "leafIds": ["src-origin::a", "src-other::x"]],
                        ],
                    ],
                    "virtualGroupMeta": [
                        "memberSourceCount": 2,
                        "sources": [
                            [
                                "sourceId": "src-origin",
                                "displayName": "Origin Pack",
                                "locator": "https://github.com/acme/origin",
                                "kind": "git",
                                "totalLeafCount": 2,
                                "assignedLeafCount": 1,
                                "isHiddenInHome": false,
                                "isWholeSource": false,
                            ],
                            [
                                "sourceId": "src-other",
                                "displayName": "Other Pack",
                                "locator": "/Users/test/other",
                                "kind": "local",
                                "localMode": "live",
                                "totalLeafCount": 1,
                                "assignedLeafCount": 1,
                                "isHiddenInHome": true,
                                "isWholeSource": true,
                            ],
                        ],
                    ],
                    "health": "ACTIVE",
                ],
                [
                    "source": [
                        "id": "src-origin",
                        "kind": "git",
                        "displayName": "Origin Pack",
                        "originalDisplayName": "Origin Pack",
                        "locator": "https://github.com/acme/origin",
                        "selectionMode": "all",
                    ],
                    "leafs": [
                        ["id": "src-origin::b", "sourceId": "src-origin", "linkName": "b", "name": "Skill B", "description": ""],
                    ],
                    "bindings": [
                        "selectedLeafIds": ["src-origin::b"],
                        "targets": [
                            "codex": ["enabled": true, "selectionState": "all", "leafIds": ["src-origin::b"]],
                        ],
                    ],
                    "movedOutLeafCount": 1,
                    "movedOutGroups": [
                        ["groupId": "vg_core", "displayName": "Core Stack", "count": 1],
                    ],
                    "health": "ACTIVE",
                ],
                [
                    "source": [
                        "id": "col_legacy",
                        "kind": "collection",
                        "displayName": "Legacy Pack",
                        "originalDisplayName": "Legacy Pack",
                        "locator": "collection:col_legacy",
                        "selectionMode": "all",
                    ],
                    "legacyFrozenCollection": true,
                    "leafs": [
                        ["id": "col_legacy::a", "sourceId": "col_legacy", "linkName": "a", "name": "Skill A", "description": ""],
                    ],
                    "bindings": [
                        "selectedLeafIds": ["col_legacy::a"],
                        "targets": [:],
                    ],
                    "health": "INACTIVE",
                ],
            ],
            "initialDrafts": [
                "vg_core": [
                    "selectedLeafIds": ["src-origin::a", "src-other::x"],
                    "enabledTargets": ["claude-code", "codex"],
                ],
                "src-origin": [
                    "selectedLeafIds": ["src-origin::b"],
                    "enabledTargets": ["codex"],
                ],
                "col_legacy": [
                    "selectedLeafIds": ["col_legacy::a"],
                    "enabledTargets": [],
                ],
            ],
        ]
    }
}

private final class DualPartialTargetQueryStub: DesktopQueryTransporting, @unchecked Sendable {
    let includeProjectScope: Bool

    init(includeProjectScope: Bool = false) {
        self.includeProjectScope = includeProjectScope
    }

    func bootstrap() async throws -> BridgeResponse {
        BridgeResponse(
            protocolVersion: "1.0",
            requestId: "boot-dual",
            command: .bootstrap,
            ok: true,
            data: AnyCodable(payload()),
            warnings: [],
            errors: []
        )
    }

    func list() async throws -> BridgeResponse {
        try await bootstrap()
    }

    private func payload() -> [String: Any] {
        var result: [String: Any] = [
            "availableTargets": ["claude-code", "codex", "cursor"],
            "summaries": [
                [
                    "source": [
                        "id": "vg_dual",
                        "kind": "virtual-group",
                        "displayName": "Dual Partial",
                        "originalDisplayName": "Dual Partial",
                        "locator": "virtual-group:vg_dual",
                        "selectionMode": "all",
                    ],
                    "leafs": [
                        ["id": "src-a::1", "sourceId": "src-a", "linkName": "one", "name": "One", "description": ""],
                        ["id": "src-b::2", "sourceId": "src-b", "linkName": "two", "name": "Two", "description": ""],
                    ],
                    "bindings": [
                        "selectedLeafIds": ["src-a::1", "src-b::2"],
                        "targets": [
                            "claude-code": ["enabled": true, "selectionState": "partial", "leafIds": ["src-a::1"]],
                            "codex": ["enabled": true, "selectionState": "partial", "leafIds": ["src-b::2"]],
                            "cursor": [
                                "enabled": includeProjectScope,
                                "selectionState": includeProjectScope ? "all" : "none",
                                "leafIds": includeProjectScope ? ["src-a::1", "src-b::2"] : [],
                            ],
                        ],
                        "enabledTargetsByLeafId": includeProjectScope
                            ? ["src-a::1": ["claude-code", "cursor"], "src-b::2": ["codex", "cursor"]]
                            : ["src-a::1": ["claude-code"], "src-b::2": ["codex"]],
                    ],
                    "health": "ACTIVE",
                ],
            ],
            "initialDrafts": [
                "vg_dual": [
                    "selectedLeafIds": ["src-a::1", "src-b::2"],
                    "enabledTargets": includeProjectScope ? ["claude-code", "codex", "cursor"] : ["claude-code", "codex"],
                    "enabledTargetsByLeafId": includeProjectScope
                        ? ["src-a::1": ["claude-code", "cursor"], "src-b::2": ["codex", "cursor"]]
                        : ["src-a::1": ["claude-code"], "src-b::2": ["codex"]],
                ],
            ],
        ]

        if includeProjectScope {
            result["selectedProjectScope"] = ["kind": "project", "projectId": "proj_1"]
            result["recentProjects"] = [
                [
                    "projectId": "proj_1",
                    "projectPath": FileManager.default.temporaryDirectory.path,
                    "title": "Demo Project",
                    "lastActivityAt": "2026-04-03T00:00:00Z",
                    "tools": ["cursor"],
                    "pathStatus": "usable",
                ],
            ]
            result["projectDrafts"] = [
                "proj_1": [
                    "vg_dual": [
                        "selectedLeafIds": ["src-a::1", "src-b::2"],
                        "enabledTargets": ["cursor"],
                        "enabledTargetsByLeafId": [
                            "src-a::1": ["cursor"],
                            "src-b::2": [],
                        ],
                    ],
                ],
            ]
        }

        return result
    }
}

private final class VirtualGroupCommandStub: DesktopCommandTransporting, @unchecked Sendable {
    struct ApplyCall {
        let sourceId: String
        let scope: ProjectScopeSelection
        let enabledTargets: [String]
        let enabledTargetsByLeafId: [String: [String]]?
    }

    var applyCalls: [ApplyCall] = []
    var upsertInputs: [VirtualGroupUpsertInput] = []
    var assignCalls: [(groupId: String, sourceId: String?)] = []
    var dissolveGroupIds: [String] = []
    var upgradeCollectionIds: [String] = []

    func apply(
        sourceId: String,
        scope: ProjectScopeSelection,
        selectedLeafIds: [String],
        enabledTargets: [String],
        expectedUpdatedAt: String?
    ) async throws -> BridgeResponse {
        try await apply(
            sourceId: sourceId,
            scope: scope,
            selectedLeafIds: selectedLeafIds,
            enabledTargets: enabledTargets,
            enabledTargetsByLeafId: nil,
            expectedUpdatedAt: expectedUpdatedAt
        )
    }

    func apply(
        sourceId: String,
        scope: ProjectScopeSelection,
        selectedLeafIds: [String],
        enabledTargets: [String],
        enabledTargetsByLeafId: [String: [String]]?,
        expectedUpdatedAt: String?
    ) async throws -> BridgeResponse {
        applyCalls.append(ApplyCall(
            sourceId: sourceId,
            scope: scope,
            enabledTargets: enabledTargets,
            enabledTargetsByLeafId: enabledTargetsByLeafId
        ))
        var draftPayload: [String: Any] = [
            "selectedLeafIds": selectedLeafIds,
            "enabledTargets": enabledTargets,
        ]
        if let enabledTargetsByLeafId {
            draftPayload["enabledTargetsByLeafId"] = enabledTargetsByLeafId
        }
        return BridgeResponse(
            protocolVersion: "1.0",
            requestId: "apply",
            command: .apply,
            ok: true,
            data: AnyCodable([
                "draft": draftPayload,
            ]),
            warnings: [],
            errors: []
        )
    }

    func upsertVirtualGroup(_ input: VirtualGroupUpsertInput) async throws -> BridgeResponse {
        upsertInputs.append(input)
        return BridgeResponse(
            protocolVersion: "1.0",
            requestId: "upsert",
            command: .upsertVirtualGroup,
            ok: true,
            data: AnyCodable([
                "group": [
                    "id": input.groupId ?? "vg_created",
                    "displayName": input.displayName ?? "New Group",
                    "createdAt": "2026-04-03T00:00:00Z",
                    "updatedAt": "2026-04-03T00:00:00Z",
                ],
            ]),
            warnings: [],
            errors: []
        )
    }

    func assignToVirtualGroup(
        groupId: String,
        sourceId: String?,
        leafId: String?,
        relativePath: String?,
        wholeSourceIds: [String]?,
        leafRefs: [VirtualGroupLeafRefPayload]?,
        explicitOriginLeafRefs: [VirtualGroupLeafRefPayload]?,
        includeExceptions: Bool?
    ) async throws -> BridgeResponse {
        assignCalls.append((groupId: groupId, sourceId: sourceId))
        return BridgeResponse(
            protocolVersion: "1.0",
            requestId: "assign",
            command: .assignToVirtualGroup,
            ok: true,
            data: AnyCodable([
                "group": [
                    "id": groupId,
                    "displayName": "Core Stack",
                    "createdAt": "2026-04-01T00:00:00Z",
                    "updatedAt": "2026-04-03T00:00:00Z",
                ],
            ]),
            warnings: [],
            errors: []
        )
    }

    func dissolveVirtualGroup(groupId: String) async throws -> BridgeResponse {
        dissolveGroupIds.append(groupId)
        return BridgeResponse(
            protocolVersion: "1.0",
            requestId: "dissolve",
            command: .dissolveVirtualGroup,
            ok: true,
            data: AnyCodable(["groupId": groupId]),
            warnings: [],
            errors: []
        )
    }

    func upgradeLegacyCollection(collectionId: String) async throws -> BridgeResponse {
        upgradeCollectionIds.append(collectionId)
        return BridgeResponse(
            protocolVersion: "1.0",
            requestId: "upgrade",
            command: .upgradeLegacyCollection,
            ok: true,
            data: AnyCodable([
                "group": [
                    "id": "vg_upgraded",
                    "displayName": "Legacy Pack",
                    "createdAt": "2026-04-03T00:00:00Z",
                    "updatedAt": "2026-04-03T00:00:00Z",
                ],
                "recoveredSourceIds": ["recovered-1"],
            ]),
            warnings: [],
            errors: []
        )
    }
}
