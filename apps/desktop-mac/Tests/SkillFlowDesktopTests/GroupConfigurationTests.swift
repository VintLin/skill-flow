import XCTest
import Observation

@testable import SkillFlowDesktop

@MainActor
final class GroupConfigurationTests: XCTestCase {
    func testEditUpdatesImmediatelyAndPersistsConfiguration() async throws {
        let command = RecordingGroupConfigurationCommand()
        let module = GroupConfiguration(commandFacade: command)
        module.applySnapshots([makeSnapshot()])

        module.edit(
            sourceId: "alpha",
            scope: .global,
            intent: .setSkill(identifier: "alpha-b", enabled: true)
        )

        XCTAssertEqual(
            module.configuration(for: "alpha", scope: .global),
            .init(selectedLeafIds: ["alpha-a", "alpha-b"], enabledTargets: ["codex"])
        )
        await waitUntil { await command.calls().count == 1 }
        XCTAssertEqual(module.state(for: "alpha", scope: .global)?.phase, .saved)
        let calls = await command.calls()
        XCTAssertEqual(calls.first?.selectedLeafIds, ["alpha-a", "alpha-b"])
    }

    func testLatestEditIsSubmittedAfterTheCurrentSaveCompletes() async throws {
        let command = RecordingGroupConfigurationCommand()
        await command.pauseNextApply()
        let module = GroupConfiguration(commandFacade: command)
        module.applySnapshots([makeSnapshot()])

        module.edit(
            sourceId: "alpha",
            scope: .global,
            intent: .setSkill(identifier: "alpha-b", enabled: true)
        )
        await waitUntil { await command.calls().count == 1 }

        module.edit(
            sourceId: "alpha",
            scope: .global,
            intent: .setTarget(identifier: "cursor", enabled: true)
        )

        XCTAssertEqual(module.state(for: "alpha", scope: .global)?.phase, .pending)
        await command.releaseApply()
        await waitUntil { await command.calls().count == 2 }

        let calls = await command.calls()
        XCTAssertEqual(calls[1].enabledTargets, ["codex", "cursor"])
        XCTAssertEqual(module.state(for: "alpha", scope: .global)?.phase, .saved)
    }

    func testFailedSaveRetainsLatestConfigurationAndRetryUsesIt() async throws {
        let command = RecordingGroupConfigurationCommand()
        await command.enqueueFailure()
        let module = GroupConfiguration(commandFacade: command)
        module.applySnapshots([makeSnapshot()])

        module.edit(
            sourceId: "alpha",
            scope: .global,
            intent: .setSkill(identifier: "alpha-b", enabled: true)
        )
        await waitUntil { module.state(for: "alpha", scope: .global)?.phase == .failed }

        XCTAssertEqual(
            module.configuration(for: "alpha", scope: .global),
            .init(selectedLeafIds: ["alpha-a", "alpha-b"], enabledTargets: ["codex"])
        )

        module.retry(sourceId: "alpha", scope: .global)
        await waitUntil { module.state(for: "alpha", scope: .global)?.phase == .saved }

        let calls = await command.calls()
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls[1].selectedLeafIds, ["alpha-a", "alpha-b"])
    }

    func testProjectScopesKeepIndependentConfigurations() async throws {
        let command = RecordingGroupConfigurationCommand()
        let module = GroupConfiguration(commandFacade: command)
        module.applySnapshots([makeSnapshot()])
        module.applyPersistedConfigurations(
            global: [:],
            projects: ["repo-a": ["alpha": .init(selectedLeafIds: ["alpha-b"], enabledTargets: ["cursor"])]]
        )

        XCTAssertEqual(
            module.configuration(for: "alpha", scope: .project("repo-a")),
            .init(selectedLeafIds: ["alpha-b"], enabledTargets: ["cursor"])
        )
        XCTAssertEqual(
            module.configuration(for: "alpha", scope: .global),
            .init(selectedLeafIds: ["alpha-a"], enabledTargets: ["codex"])
        )
    }

    func testExternalSourceIsReadOnly() async throws {
        let command = RecordingGroupConfigurationCommand()
        let module = GroupConfiguration(commandFacade: command)
        module.applySnapshots([makeSnapshot(ownership: "external")])

        module.edit(
            sourceId: "alpha",
            scope: .global,
            intent: .setSkill(identifier: "alpha-b", enabled: true)
        )

        XCTAssertEqual(module.state(for: "alpha", scope: .global)?.phase, .readOnly)
        let calls = await command.calls()
        XCTAssertEqual(calls.count, 0)
    }

    func testUnavailableTargetEntersConflictWithoutSubmitting() async throws {
        let command = RecordingGroupConfigurationCommand()
        let module = GroupConfiguration(commandFacade: command)
        module.applySnapshots([makeSnapshot()])

        module.edit(
            sourceId: "alpha",
            scope: .global,
            intent: .setTarget(identifier: "missing-agent", enabled: true)
        )

        XCTAssertEqual(module.state(for: "alpha", scope: .global)?.phase, .conflicted)
        XCTAssertEqual(
            module.state(for: "alpha", scope: .global)?.detail,
            "The requested Skill or Agent is no longer available."
        )
        let calls = await command.calls()
        XCTAssertEqual(calls.count, 0)
    }

    func testRefreshDoesNotOverwritePendingConfiguration() async throws {
        let command = RecordingGroupConfigurationCommand()
        await command.pauseNextApply()
        let module = GroupConfiguration(commandFacade: command)
        module.applySnapshots([makeSnapshot()])

        module.edit(
            sourceId: "alpha",
            scope: .global,
            intent: .setSkill(identifier: "alpha-b", enabled: true)
        )
        await waitUntil { await command.calls().count == 1 }

        module.applySnapshots([
            GroupConfiguration.SourceSnapshot(
                sourceId: "alpha",
                ownership: "managed",
                leafs: [
                    .init(id: "alpha-a", linkName: "alpha-a"),
                    .init(id: "alpha-b", linkName: "alpha-b"),
                ],
                selectedLeafIds: [],
                enabledTargets: [],
                targetLeafIdsByTarget: [:]
            )
        ])

        XCTAssertEqual(
            module.configuration(for: "alpha", scope: .global),
            .init(selectedLeafIds: ["alpha-a", "alpha-b"], enabledTargets: ["codex"])
        )
        await command.releaseApply()
        await waitUntil { module.state(for: "alpha", scope: .global)?.phase == .saved }
    }

    func testRefreshPreservesConfigurationAcknowledgedBySuccessfulSave() async throws {
        let command = RecordingGroupConfigurationCommand()
        let module = GroupConfiguration(commandFacade: command)
        module.applySnapshots([makeSnapshot()])

        module.edit(
            sourceId: "alpha",
            scope: .global,
            intent: .setSkill(identifier: "alpha-b", enabled: true)
        )
        await waitUntil { module.state(for: "alpha", scope: .global)?.phase == .saved }

        module.applySnapshots([makeSnapshot()])

        XCTAssertEqual(
            module.configuration(for: "alpha", scope: .global),
            .init(selectedLeafIds: ["alpha-a", "alpha-b"], enabledTargets: ["codex"])
        )
    }

    func testRefreshMarksUnavailablePendingSkillAsConflicted() async throws {
        let command = RecordingGroupConfigurationCommand()
        await command.pauseNextApply()
        let module = GroupConfiguration(commandFacade: command)
        module.applySnapshots([makeSnapshot()])

        module.edit(
            sourceId: "alpha",
            scope: .global,
            intent: .setSkill(identifier: "alpha-b", enabled: true)
        )
        await waitUntil { await command.calls().count == 1 }

        module.applySnapshots([
            GroupConfiguration.SourceSnapshot(
                sourceId: "alpha",
                ownership: "managed",
                leafs: [.init(id: "alpha-a", linkName: "alpha-a")],
                selectedLeafIds: ["alpha-a"],
                enabledTargets: ["codex"],
                targetLeafIdsByTarget: ["codex": ["alpha-a"]]
            )
        ])

        XCTAssertEqual(module.state(for: "alpha", scope: .global)?.phase, .conflicted)
        await command.releaseApply()
    }

    func testTerminationDiscardsPendingEditButLetsInFlightSaveFinish() async throws {
        let command = RecordingGroupConfigurationCommand()
        await command.pauseNextApply()
        let module = GroupConfiguration(commandFacade: command)
        module.applySnapshots([makeSnapshot()])

        module.edit(
            sourceId: "alpha",
            scope: .global,
            intent: .setSkill(identifier: "alpha-b", enabled: true)
        )
        await waitUntil { await command.calls().count == 1 }

        module.edit(
            sourceId: "alpha",
            scope: .global,
            intent: .setTarget(identifier: "cursor", enabled: true)
        )
        module.discardQueuedEditsForTermination()
        await command.releaseApply()
        await waitUntil { module.state(for: "alpha", scope: .global)?.phase == .saved }

        let calls = await command.calls()
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls[0].enabledTargets, ["codex"])
        XCTAssertEqual(
            module.configuration(for: "alpha", scope: .global),
            .init(selectedLeafIds: ["alpha-a", "alpha-b"], enabledTargets: ["codex"])
        )
    }

    func testSequentialAndQueuedProjectEditsAdvanceExpectedUpdatedAtRevision() async {
        let command = RecordingGroupConfigurationCommand()
        await command.setResponseRevisions(["2026-04-01T00:00:02.000Z", "2026-04-01T00:00:03.000Z", "2026-04-01T00:00:04.000Z"])
        let module = GroupConfiguration(commandFacade: command)
        module.applySnapshots([makeSnapshot()])
        module.applyPersistedConfigurations(
            global: [:],
            projects: [
                "repo-a": [
                    "alpha": .init(
                        selectedLeafIds: ["alpha-a"],
                        enabledTargets: ["codex"],
                        expectedUpdatedAt: "2026-04-01T00:00:01.000Z"
                    )
                ]
            ]
        )

        await command.pauseNextApply()
        module.edit(
            sourceId: "alpha",
            scope: .project("repo-a"),
            intent: .setSkill(identifier: "alpha-b", enabled: true)
        )
        await waitUntil { await command.calls().count == 1 }

        // Queued edit while first save is still in flight must receive the new revision returned by save #1.
        module.edit(
            sourceId: "alpha",
            scope: .project("repo-a"),
            intent: .setTarget(identifier: "cursor", enabled: true)
        )
        await command.releaseApply()
        await module.waitForSettled(sourceId: "alpha", scope: .project("repo-a"))

        // Subsequent .replace edit must also carry forward the revision returned by save #2.
        module.edit(
            sourceId: "alpha",
            scope: .project("repo-a"),
            intent: .replace(.init(selectedLeafIds: ["alpha-a"], enabledTargets: ["codex"]))
        )
        await module.waitForSettled(sourceId: "alpha", scope: .project("repo-a"))

        let calls = await command.calls()
        XCTAssertEqual(calls.count, 3)
        XCTAssertEqual(calls[0].expectedUpdatedAt, "2026-04-01T00:00:01.000Z")
        XCTAssertEqual(calls[1].expectedUpdatedAt, "2026-04-01T00:00:02.000Z")
        XCTAssertEqual(calls[2].expectedUpdatedAt, "2026-04-01T00:00:03.000Z")
        XCTAssertEqual(
            module.configuration(for: "alpha", scope: .project("repo-a"))?.expectedUpdatedAt,
            "2026-04-01T00:00:04.000Z"
        )
    }

    func testOptimisticEditNotifiesObservationBeforeSaveCompletes() async {
        let command = RecordingGroupConfigurationCommand()
        let module = GroupConfiguration(commandFacade: command)
        module.applySnapshots([makeSnapshot()])

        await command.pauseNextApply()

        let observedChange = expectation(description: "configuration invalidates immediately on optimistic edit")
        withObservationTracking {
            _ = module.configuration(for: "alpha", scope: .global)
        } onChange: {
            observedChange.fulfill()
        }

        module.edit(
            sourceId: "alpha",
            scope: .global,
            intent: .setSkill(identifier: "alpha-b", enabled: true)
        )

        await fulfillment(of: [observedChange], timeout: 3)
        XCTAssertEqual(module.state(for: "alpha", scope: .global)?.phase, .saving)
        await command.releaseApply()
        await module.waitForSettled(sourceId: "alpha", scope: .global)
    }

    private func makeSnapshot(ownership: String = "managed") -> GroupConfiguration.SourceSnapshot {
        GroupConfiguration.SourceSnapshot(
            sourceId: "alpha",
            ownership: ownership,
            leafs: [
                .init(id: "alpha-a", linkName: "alpha-a"),
                .init(id: "alpha-b", linkName: "alpha-b"),
            ],
            selectedLeafIds: ["alpha-a"],
            enabledTargets: ["codex"],
            targetLeafIdsByTarget: ["codex": ["alpha-a"], "cursor": []]
        )
    }

    func testEnabledGroupCountReflectsPersistedAndLiveProjectConfigurations() {
        let facade = RecordingGroupConfigurationCommand()
        let configuration = GroupConfiguration(commandFacade: facade)
        configuration.applySnapshots([
            GroupConfiguration.SourceSnapshot(
                sourceId: "source-a",
                ownership: "managed",
                leafs: [GroupConfiguration.Leaf(id: "leaf-a", linkName: "a")],
                selectedLeafIds: ["leaf-a"],
                enabledTargets: ["claude-code"],
                targetLeafIdsByTarget: ["claude-code": ["leaf-a"]]
            ),
            GroupConfiguration.SourceSnapshot(
                sourceId: "source-b",
                ownership: "managed",
                leafs: [GroupConfiguration.Leaf(id: "leaf-b", linkName: "b")],
                selectedLeafIds: ["leaf-b"],
                enabledTargets: ["codex"],
                targetLeafIdsByTarget: ["codex": ["leaf-b"]]
            ),
        ])
        configuration.applyPersistedConfigurations(
            global: [:],
            projects: [
                "proj-1": [
                    "source-a": GroupConfiguration.Configuration(selectedLeafIds: ["leaf-a"], enabledTargets: ["claude-code"]),
                    "source-b": GroupConfiguration.Configuration(selectedLeafIds: ["leaf-b"], enabledTargets: []),
                ],
                "proj-2": [:],
            ]
        )

        XCTAssertEqual(configuration.enabledGroupCount(for: .project("proj-1"), sourceIds: ["source-a", "source-b"]), 1)
        XCTAssertEqual(configuration.enabledGroupCount(for: .project("proj-2"), sourceIds: ["source-a", "source-b"]), 0)
        XCTAssertEqual(configuration.enabledGroupCount(for: .global, sourceIds: ["source-a", "source-b"]), 2)
    }

    func testSetTargetUsesWorkspaceAvailableTargetsWhenSnapshotBindingsOnlyContainEnabledTargets() async throws {
        let command = RecordingGroupConfigurationCommand()
        let module = GroupConfiguration(commandFacade: command)
        let snapshot = GroupConfiguration.SourceSnapshot(
            sourceId: "ego-browser",
            ownership: "managed",
            selectionMode: "all",
            leafs: [.init(id: "ego-browser:.", linkName: "ego-browser")],
            selectedLeafIds: [],
            enabledTargets: ["claude-code"],
            targetLeafIdsByTarget: ["claude-code": ["ego-browser:."]]
        )
        module.applySnapshots([snapshot], availableTargets: ["antigravity", "claude-code", "codex", "grok-build"])

        module.edit(
            sourceId: "ego-browser",
            scope: .global,
            intent: .setTarget(identifier: "codex", enabled: true)
        )
        await module.waitForSettled(sourceId: "ego-browser", scope: .global)
        XCTAssertEqual(module.state(for: "ego-browser", scope: .global)?.phase, .saved)
        XCTAssertEqual(module.configuration(for: "ego-browser", scope: .global)?.enabledTargets, ["claude-code", "codex"])

        module.edit(
            sourceId: "ego-browser",
            scope: .global,
            intent: .setTarget(identifier: "codex", enabled: false)
        )
        await module.waitForSettled(sourceId: "ego-browser", scope: .global)
        XCTAssertEqual(module.state(for: "ego-browser", scope: .global)?.phase, .saved)
        XCTAssertEqual(module.configuration(for: "ego-browser", scope: .global)?.enabledTargets, ["claude-code"])

        module.edit(
            sourceId: "ego-browser",
            scope: .global,
            intent: .setTarget(identifier: "missing-agent", enabled: true)
        )
        XCTAssertEqual(module.state(for: "ego-browser", scope: .global)?.phase, .conflicted)
    }

    func testSetTargetAllowsDisablingAlreadyEnabledTargetAfterReplaceOrRemoval() async throws {
        let command = RecordingGroupConfigurationCommand()
        let module = GroupConfiguration(commandFacade: command)
        let snapshot = GroupConfiguration.SourceSnapshot(
            sourceId: "ego-browser",
            ownership: "managed",
            selectionMode: "all",
            leafs: [.init(id: "ego-browser:.", linkName: "ego-browser")],
            selectedLeafIds: [],
            enabledTargets: ["claude-code"],
            targetLeafIdsByTarget: ["claude-code": ["ego-browser:."]]
        )
        module.applySnapshots([snapshot], availableTargets: ["codex"])

        module.edit(
            sourceId: "ego-browser",
            scope: .global,
            intent: .replace(.init(selectedLeafIds: ["ego-browser:."], enabledTargets: ["claude-code", "codex", "grok-build"]))
        )
        await module.waitForSettled(sourceId: "ego-browser", scope: .global)

        // Disabling a target currently enabled in desired configuration must work even if it is not in availableTargets.
        module.edit(
            sourceId: "ego-browser",
            scope: .global,
            intent: .setTarget(identifier: "grok-build", enabled: false)
        )
        await module.waitForSettled(sourceId: "ego-browser", scope: .global)
        XCTAssertEqual(module.state(for: "ego-browser", scope: .global)?.phase, .saved)
        XCTAssertEqual(module.configuration(for: "ego-browser", scope: .global)?.enabledTargets, ["claude-code", "codex"])
    }

    func testRefreshWithEnabledOnlyBindingsDoesNotConflictInFlightTargetEnable() async throws {
        let command = RecordingGroupConfigurationCommand()
        await command.pauseNextApply()
        let module = GroupConfiguration(commandFacade: command)
        let snapshot = GroupConfiguration.SourceSnapshot(
            sourceId: "ego-browser",
            ownership: "managed",
            selectionMode: "all",
            leafs: [.init(id: "ego-browser:.", linkName: "ego-browser")],
            selectedLeafIds: [],
            enabledTargets: ["claude-code"],
            targetLeafIdsByTarget: ["claude-code": ["ego-browser:."]]
        )
        module.applySnapshots([snapshot], availableTargets: ["claude-code", "codex"])

        module.edit(
            sourceId: "ego-browser",
            scope: .global,
            intent: .setTarget(identifier: "codex", enabled: true)
        )
        await waitUntil { await command.calls().count == 1 }

        module.applySnapshots([snapshot], availableTargets: ["claude-code", "codex"])
        XCTAssertEqual(module.state(for: "ego-browser", scope: .global)?.phase, .saving)

        await command.releaseApply()
        await module.waitForSettled(sourceId: "ego-browser", scope: .global)
        XCTAssertEqual(module.state(for: "ego-browser", scope: .global)?.phase, .saved)
        XCTAssertEqual(module.configuration(for: "ego-browser", scope: .global)?.enabledTargets, ["claude-code", "codex"])
    }

    func testFinishSaveHonorsBackendDraftWhenSummaryOmitsFlatConfigurationFields() async throws {
        let command = RecordingGroupConfigurationCommand()
        await command.setCustomNextResponse(
            BridgeResponse(
                protocolVersion: "1.0",
                requestId: UUID().uuidString,
                command: .apply,
                ok: true,
                data: AnyCodable([
                    "draft": [
                        "selectedLeafIds": ["alpha-a", "alpha-b"],
                        "enabledTargets": ["codex", "cursor"],
                        "expectedUpdatedAt": "2026-12-07T13:00:00.000Z",
                    ],
                    "summary": [
                        "source": ["id": "alpha"],
                        "bindings": [
                            "selectedLeafIds": ["alpha-a", "alpha-b"],
                            "targets": [
                                "codex": ["enabled": true, "leafIds": ["alpha-a", "alpha-b"]],
                                "cursor": ["enabled": true, "leafIds": ["alpha-a", "alpha-b"]],
                            ],
                        ],
                    ],
                ]),
                warnings: [],
                errors: []
            )
        )
        let module = GroupConfiguration(commandFacade: command)
        var savedConfiguration: GroupConfiguration.Configuration?
        module.onSaved = { _, _, configuration in
            savedConfiguration = configuration
        }
        module.applySnapshots([makeSnapshot()], availableTargets: ["codex", "cursor"])

        module.edit(
            sourceId: "alpha",
            scope: .global,
            intent: .setTarget(identifier: "cursor", enabled: true)
        )
        await module.waitForSettled(sourceId: "alpha", scope: .global)

        XCTAssertEqual(
            savedConfiguration,
            .init(
                selectedLeafIds: ["alpha-a", "alpha-b"],
                enabledTargets: ["codex", "cursor"],
                expectedUpdatedAt: "2026-12-07T13:00:00.000Z"
            )
        )
    }

    func testApplyPersistedConfigurationsPreservesFailedConflictedAndSavedEntries() async throws {
        let command = RecordingGroupConfigurationCommand()
        let module = GroupConfiguration(commandFacade: command)
        let savedSnapshot = makeSnapshot()
        let failedSnapshot = GroupConfiguration.SourceSnapshot(
            sourceId: "beta",
            ownership: "managed",
            leafs: [
                .init(id: "beta-a", linkName: "beta-a"),
                .init(id: "beta-b", linkName: "beta-b"),
            ],
            selectedLeafIds: ["beta-a"],
            enabledTargets: ["codex"],
            targetLeafIdsByTarget: ["codex": ["beta-a"], "cursor": []]
        )
        module.applySnapshots([savedSnapshot, failedSnapshot], availableTargets: ["codex", "cursor"])

        // 1. Alpha completes a save (.saved).
        module.edit(
            sourceId: "alpha",
            scope: .global,
            intent: .setSkill(identifier: "alpha-b", enabled: true)
        )
        await module.waitForSettled(sourceId: "alpha", scope: .global)
        XCTAssertEqual(module.state(for: "alpha", scope: .global)?.phase, .saved)

        // 2. Beta fails a save (.failed with unsaved desired edit).
        await command.enqueueFailure()
        module.edit(
            sourceId: "beta",
            scope: .global,
            intent: .setSkill(identifier: "beta-b", enabled: true)
        )
        await module.waitForSettled(sourceId: "beta", scope: .global)
        XCTAssertEqual(module.state(for: "beta", scope: .global)?.phase, .failed)

        // 3. Stale refresh delivers older persisted configurations for both.
        module.applyPersistedConfigurations(
            global: [
                "alpha": .init(selectedLeafIds: ["alpha-a"], enabledTargets: ["codex"]),
                "beta": .init(selectedLeafIds: ["beta-a"], enabledTargets: ["codex"]),
            ],
            projects: [:]
        )

        XCTAssertEqual(module.state(for: "alpha", scope: .global)?.phase, .saved)
        XCTAssertEqual(
            module.configuration(for: "alpha", scope: .global),
            .init(selectedLeafIds: ["alpha-a", "alpha-b"], enabledTargets: ["codex"])
        )
        XCTAssertEqual(module.state(for: "beta", scope: .global)?.phase, .failed)
        XCTAssertEqual(
            module.configuration(for: "beta", scope: .global),
            .init(selectedLeafIds: ["beta-a", "beta-b"], enabledTargets: ["codex"])
        )
    }

    func testReconcileSavedEntriesAllowsPersistedRefreshAfterOutOfBandMutation() async throws {
        let command = RecordingGroupConfigurationCommand()
        let module = GroupConfiguration(commandFacade: command)
        module.applySnapshots([makeSnapshot()], availableTargets: ["codex", "cursor"])

        module.edit(
            sourceId: "alpha",
            scope: .global,
            intent: .setSkill(identifier: "alpha-b", enabled: true)
        )
        await module.waitForSettled(sourceId: "alpha", scope: .global)
        XCTAssertEqual(module.state(for: "alpha", scope: .global)?.phase, .saved)

        module.reconcileSavedEntries(for: .global)
        module.applyPersistedConfigurations(
            global: [
                "alpha": .init(selectedLeafIds: ["alpha-a", "alpha-b"], enabledTargets: ["codex", "cursor"]),
            ],
            projects: [:]
        )

        XCTAssertEqual(
            module.configuration(for: "alpha", scope: .global),
            .init(selectedLeafIds: ["alpha-a", "alpha-b"], enabledTargets: ["codex", "cursor"])
        )
        XCTAssertEqual(module.state(for: "alpha", scope: .global)?.phase, .idle)
    }

    func testQueuedValidPendingEditStillSubmitsWhenSubsequentInvalidEditConflictsInFlight() async throws {
        let command = RecordingGroupConfigurationCommand()
        await command.pauseNextApply()
        let module = GroupConfiguration(commandFacade: command)
        module.applySnapshots([makeSnapshot()], availableTargets: ["codex", "cursor"])

        module.edit(
            sourceId: "alpha",
            scope: .global,
            intent: .setSkill(identifier: "alpha-b", enabled: true)
        )
        await waitUntil { await command.calls().count == 1 }

        // Queue valid target change while first save is in flight.
        module.edit(
            sourceId: "alpha",
            scope: .global,
            intent: .setTarget(identifier: "cursor", enabled: true)
        )
        XCTAssertEqual(module.state(for: "alpha", scope: .global)?.phase, .pending)

        // Trigger an invalid target edit while first save is still in flight.
        module.edit(
            sourceId: "alpha",
            scope: .global,
            intent: .setTarget(identifier: "missing-agent", enabled: true)
        )
        XCTAssertEqual(module.state(for: "alpha", scope: .global)?.phase, .conflicted)

        await command.releaseApply()
        await module.waitForSettled(sourceId: "alpha", scope: .global)

        let calls = await command.calls()
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls[1].enabledTargets, ["codex", "cursor"])
        XCTAssertEqual(module.state(for: "alpha", scope: .global)?.phase, .saved)
    }

    func testRetryStaleConflictedSelectionDoesNotSubmitRemovedLeaf() async throws {
        let command = RecordingGroupConfigurationCommand()
        await command.pauseNextApply()
        let module = GroupConfiguration(commandFacade: command)
        module.applySnapshots([makeSnapshot()], availableTargets: ["codex", "cursor"])

        module.edit(
            sourceId: "alpha",
            scope: .global,
            intent: .setSkill(identifier: "alpha-b", enabled: true)
        )
        await waitUntil { await command.calls().count == 1 }

        // Snapshot refresh removes alpha-b while desired still contains alpha-b.
        module.applySnapshots([
            GroupConfiguration.SourceSnapshot(
                sourceId: "alpha",
                ownership: "managed",
                leafs: [.init(id: "alpha-a", linkName: "alpha-a")],
                selectedLeafIds: ["alpha-a"],
                enabledTargets: ["codex"],
                targetLeafIdsByTarget: ["codex": ["alpha-a"]]
            )
        ])
        await command.releaseApply()
        await module.waitForSettled(sourceId: "alpha", scope: .global)
        XCTAssertEqual(module.state(for: "alpha", scope: .global)?.phase, .conflicted)

        module.retry(sourceId: "alpha", scope: .global)
        let calls = await command.calls()
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(module.state(for: "alpha", scope: .global)?.phase, .conflicted)
    }

    func testRemovedSourceDoesNotFireOnSavedAfterInFlightApplyCompletes() async throws {
        let command = RecordingGroupConfigurationCommand()
        await command.pauseNextApply()
        let module = GroupConfiguration(commandFacade: command)
        var savedCount = 0
        module.onSaved = { _, _, _ in
            savedCount += 1
        }
        module.applySnapshots([makeSnapshot()], availableTargets: ["codex", "cursor"])

        module.edit(
            sourceId: "alpha",
            scope: .global,
            intent: .setSkill(identifier: "alpha-b", enabled: true)
        )
        await waitUntil { await command.calls().count == 1 }

        module.removeSource("alpha")
        await command.releaseApply()
        try? await Task.sleep(for: .milliseconds(20))

        XCTAssertEqual(savedCount, 0)
        XCTAssertNil(module.configuration(for: "alpha", scope: .global))
    }

    private func waitUntil(
        timeout: Duration = .seconds(3),
        condition: @escaping @MainActor () async -> Bool
    ) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Condition was not satisfied before timeout")
    }
}

private actor GroupConfigurationCommandStore {
    struct Call: Equatable {
        let sourceId: String
        let scope: ProjectScopeSelection
        let selectedLeafIds: [String]
        let enabledTargets: [String]
        let expectedUpdatedAt: String?
    }

    var calls: [Call] = []
    var shouldFailNext = false
    var shouldPauseNext = false
    var responseRevisions: [String] = []
    var customNextResponse: BridgeResponse?
    var release: CheckedContinuation<Void, Never>?

    func apply(
        sourceId: String,
        scope: ProjectScopeSelection,
        selectedLeafIds: [String],
        enabledTargets: [String],
        expectedUpdatedAt: String?
    ) async throws -> BridgeResponse {
        calls.append(Call(
            sourceId: sourceId,
            scope: scope,
            selectedLeafIds: selectedLeafIds,
            enabledTargets: enabledTargets,
            expectedUpdatedAt: expectedUpdatedAt
        ))

        if shouldPauseNext {
            shouldPauseNext = false
            await withCheckedContinuation { continuation in
                release = continuation
            }
        }

        if shouldFailNext {
            shouldFailNext = false
            throw NSError(domain: "GroupConfigurationTests", code: 1)
        }

        if let customNextResponse {
            self.customNextResponse = nil
            return customNextResponse
        }

        let nextRevision = responseRevisions.isEmpty ? expectedUpdatedAt : responseRevisions.removeFirst()
        return .configurationSuccess(
            selectedLeafIds: selectedLeafIds,
            enabledTargets: enabledTargets,
            expectedUpdatedAt: nextRevision
        )
    }

    func setResponseRevisions(_ revisions: [String]) {
        responseRevisions = revisions
    }

    func setCustomNextResponse(_ response: BridgeResponse) {
        customNextResponse = response
    }

    func pauseNextApply() {
        shouldPauseNext = true
    }

    func releaseApply() {
        release?.resume()
        release = nil
    }

    func enqueueFailure() {
        shouldFailNext = true
    }
}

private final class RecordingGroupConfigurationCommand: DesktopSourceApplying, @unchecked Sendable {
    private let store = GroupConfigurationCommandStore()

    func apply(
        sourceId: String,
        scope: ProjectScopeSelection,
        selectedLeafIds: [String],
        enabledTargets: [String],
        expectedUpdatedAt: String?
    ) async throws -> BridgeResponse {
        try await store.apply(
            sourceId: sourceId,
            scope: scope,
            selectedLeafIds: selectedLeafIds,
            enabledTargets: enabledTargets,
            expectedUpdatedAt: expectedUpdatedAt
        )
    }

    func calls() async -> [GroupConfigurationCommandStore.Call] {
        await store.calls
    }

    func pauseNextApply() async {
        await store.pauseNextApply()
    }

    func releaseApply() async {
        await store.releaseApply()
    }

    func enqueueFailure() async {
        await store.enqueueFailure()
    }

    func setResponseRevisions(_ revisions: [String]) async {
        await store.setResponseRevisions(revisions)
    }

    func setCustomNextResponse(_ response: BridgeResponse) async {
        await store.setCustomNextResponse(response)
    }
}

private extension BridgeResponse {
    static func configurationSuccess(
        selectedLeafIds: [String],
        enabledTargets: [String],
        expectedUpdatedAt: String? = nil
    ) -> BridgeResponse {
        var draft: [String: Any] = [
            "selectedLeafIds": selectedLeafIds,
            "enabledTargets": enabledTargets,
        ]
        if let expectedUpdatedAt {
            draft["expectedUpdatedAt"] = expectedUpdatedAt
        }
        let targets = Dictionary(
            uniqueKeysWithValues: enabledTargets.map { target in
                (target, [
                    "enabled": true,
                    "leafIds": selectedLeafIds,
                ] as [String: Any])
            }
        )
        return BridgeResponse(
            protocolVersion: "1.0",
            requestId: UUID().uuidString,
            command: .apply,
            ok: true,
            data: AnyCodable([
                "actions": [],
                "draft": draft,
                "summary": [
                    "source": ["id": "alpha"],
                    "bindings": [
                        "selectedLeafIds": selectedLeafIds,
                        "resolvedSelectedLeafCount": selectedLeafIds.count,
                        "targets": targets,
                    ],
                    "activeTargetCount": enabledTargets.count,
                ],
            ]),
            warnings: [],
            errors: []
        )
    }
}
