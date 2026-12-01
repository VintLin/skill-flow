import XCTest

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

    private func waitUntil(
        timeout: Duration = .seconds(1),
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
    }

    var calls: [Call] = []
    var shouldFailNext = false
    var shouldPauseNext = false
    var release: CheckedContinuation<Void, Never>?

    func apply(
        sourceId: String,
        scope: ProjectScopeSelection,
        selectedLeafIds: [String],
        enabledTargets: [String]
    ) async throws -> BridgeResponse {
        calls.append(Call(
            sourceId: sourceId,
            scope: scope,
            selectedLeafIds: selectedLeafIds,
            enabledTargets: enabledTargets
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

        return .configurationSuccess(
            selectedLeafIds: selectedLeafIds,
            enabledTargets: enabledTargets
        )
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
        enabledTargets: [String]
    ) async throws -> BridgeResponse {
        try await store.apply(
            sourceId: sourceId,
            scope: scope,
            selectedLeafIds: selectedLeafIds,
            enabledTargets: enabledTargets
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
}

private extension BridgeResponse {
    static func configurationSuccess(selectedLeafIds: [String], enabledTargets: [String]) -> BridgeResponse {
        BridgeResponse(
            protocolVersion: "1.0",
            requestId: UUID().uuidString,
            command: .apply,
            ok: true,
            data: AnyCodable([
                "summary": [
                    "selectedLeafIds": selectedLeafIds,
                    "enabledTargets": enabledTargets,
                ]
            ]),
            warnings: [],
            errors: []
        )
    }
}
