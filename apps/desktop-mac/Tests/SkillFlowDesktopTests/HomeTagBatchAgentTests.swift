import Foundation
import XCTest

@testable import SkillFlowDesktop

@MainActor
final class HomeTagBatchAgentTests: XCTestCase {
    private func makeCard(
        id: String,
        title: String,
        sourceKind: String = "git",
        memberSourceIds: [String] = [],
        isVirtualGroup: Bool = false
    ) -> GroupCardModel {
        GroupCardModel(
            id: id,
            title: title,
            byline: nil,
            groupPath: nil,
            sourceKind: isVirtualGroup ? "virtual-group" : sourceKind,
            sourceLocator: "https://github.com/acme/\(id).git",
            isPinned: false,
            health: "ACTIVE",
            warningCount: 0,
            errorCount: 0,
            skillSelection: .full,
            targetSelection: .full,
            stats: GroupCardStats(downloadCount: nil, starCount: nil, githubURL: nil, localPath: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [],
            targets: [],
            saveState: SaveState(phase: .idle, detail: nil),
            memberSourceIds: memberSourceIds,
            virtualGroupMeta: isVirtualGroup ? VirtualGroupMeta(memberSourceCount: 1, sources: [], missingLeafRefs: []) : nil
        )
    }

    func testActionableSourceIdsUnwrapsAuthorCardsIntersectsTaggedSetAndSkipsVirtualGroups() {
        let regularA = makeCard(id: "repo-a", title: "Repo A")
        let authorMerged = makeCard(
            id: AuthorGroupingResolver.authorGroupId(for: "@bob"),
            title: "@bob",
            sourceKind: "author-group",
            memberSourceIds: ["bob-1", "bob-2", "bob-ext"]
        )
        let virtualGroup = makeCard(id: "vg-1", title: "Virtual", isVirtualGroup: true)

        let taggedSet: Set<String> = ["repo-a", "bob-1", "bob-ext", "vg-1"]
        let actionable = HomeTagAgentBatchResolver.actionableSourceIds(
            from: [regularA, authorMerged, virtualGroup],
            taggedSourceIdSet: taggedSet,
            isActionableSource: { $0 != "bob-ext" }
        )
        // bob-2 is not in taggedSet, bob-ext is external, vg-1 is a virtual group.
        XCTAssertEqual(actionable, ["repo-a", "bob-1"])
    }

    func testToggleItemsComputeTriStateAndNextEnabledAcrossTaggedGroups() {
        let states: [String: [String: TargetSelectionTriState]] = [
            "group-a": [
                "codex": .all,
                "claude-code": .all,
                "cursor": .none,
            ],
            "group-b": [
                "codex": .all,
                "claude-code": .none,
                "cursor": .none,
            ],
        ]

        let items = HomeTagAgentBatchResolver.toggleItems(
            targetIds: ["codex", "claude-code", "cursor"],
            sourceIds: ["group-a", "group-b"],
            labelForTarget: { $0.uppercased() },
            triStateForSourceTarget: { sourceId, targetId in
                states[sourceId]?[targetId] ?? .none
            }
        )

        XCTAssertEqual(items.count, 3)

        // codex: all enabled -> next tap disables
        XCTAssertEqual(items[0].id, "codex")
        XCTAssertEqual(items[0].state, .all)
        XCTAssertEqual(items[0].enabledGroupCount, 2)
        XCTAssertFalse(items[0].nextEnabledOnTap)

        // claude-code: partial (1/2) -> next tap enables for all
        XCTAssertEqual(items[1].id, "claude-code")
        XCTAssertEqual(items[1].state, .partial)
        XCTAssertEqual(items[1].enabledGroupCount, 1)
        XCTAssertTrue(items[1].nextEnabledOnTap)

        // cursor: none (0/2) -> next tap enables for all
        XCTAssertEqual(items[2].id, "cursor")
        XCTAssertEqual(items[2].state, .none)
        XCTAssertEqual(items[2].enabledGroupCount, 0)
        XCTAssertTrue(items[2].nextEnabledOnTap)
    }

    func testBatchSetTargetPreservesExistingSkillSelectionsInEveryGroup() async {
        final class StubApplier: DesktopSourceApplying {
            func apply(
                sourceId: String,
                scope: ProjectScopeSelection,
                selectedLeafIds: [String],
                enabledTargets: [String],
                expectedUpdatedAt: String?
            ) async throws -> BridgeResponse {
                BridgeResponse(
                    protocolVersion: "1.0",
                    requestId: "req-\(sourceId)",
                    command: .apply,
                    ok: true,
                    data: AnyCodable([:]),
                    warnings: [],
                    errors: []
                )
            }
        }

        let config = GroupConfiguration(commandFacade: StubApplier())
        config.applySnapshots(
            [
                // Group A has skill a1 enabled (a2 disabled) on claude-code only.
                .init(
                    sourceId: "group-a",
                    ownership: "managed",
                    selectionMode: "selected",
                    leafs: [
                        .init(id: "a1", linkName: "a1"),
                        .init(id: "a2", linkName: "a2"),
                    ],
                    selectedLeafIds: ["a1"],
                    enabledTargets: ["claude-code"],
                    targetLeafIdsByTarget: ["claude-code": ["a1"]]
                ),
                // Group B has skill b2 enabled (b1 disabled) on no agents yet.
                .init(
                    sourceId: "group-b",
                    ownership: "managed",
                    selectionMode: "selected",
                    leafs: [
                        .init(id: "b1", linkName: "b1"),
                        .init(id: "b2", linkName: "b2"),
                    ],
                    selectedLeafIds: ["b2"],
                    enabledTargets: [],
                    targetLeafIdsByTarget: [:]
                ),
            ],
            availableTargets: ["codex", "claude-code"]
        )

        // Batch enable `codex` across Group A and Group B
        config.edit(sourceId: "group-a", scope: .global, intent: .setTarget(identifier: "codex", enabled: true))
        config.edit(sourceId: "group-b", scope: .global, intent: .setTarget(identifier: "codex", enabled: true))
        await config.waitForSettled(sourceId: "group-a", scope: .global)
        await config.waitForSettled(sourceId: "group-b", scope: .global)

        XCTAssertEqual(config.configuration(for: "group-a", scope: .global)?.selectedLeafIds, ["a1"])
        XCTAssertEqual(Set(config.configuration(for: "group-a", scope: .global)?.enabledTargets ?? []), ["claude-code", "codex"])
        XCTAssertEqual(config.configuration(for: "group-b", scope: .global)?.selectedLeafIds, ["b2"])
        XCTAssertEqual(Set(config.configuration(for: "group-b", scope: .global)?.enabledTargets ?? []), ["codex"])

        // Batch disable `codex` across Group A and Group B -> skill selections remain intact!
        config.edit(sourceId: "group-a", scope: .global, intent: .setTarget(identifier: "codex", enabled: false))
        config.edit(sourceId: "group-b", scope: .global, intent: .setTarget(identifier: "codex", enabled: false))
        await config.waitForSettled(sourceId: "group-a", scope: .global)
        await config.waitForSettled(sourceId: "group-b", scope: .global)

        XCTAssertEqual(config.configuration(for: "group-a", scope: .global)?.selectedLeafIds, ["a1"])
        XCTAssertEqual(config.configuration(for: "group-a", scope: .global)?.enabledTargets, ["claude-code"])
        XCTAssertEqual(config.configuration(for: "group-b", scope: .global)?.selectedLeafIds, ["b2"])
        XCTAssertEqual(config.configuration(for: "group-b", scope: .global)?.enabledTargets, [])
    }
}
