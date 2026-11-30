import XCTest

@testable import SkillFlowDesktop

@MainActor
final class GroupConfigurationTests: XCTestCase {
    func testEditUpdatesConfigurationAndPersistsThroughTheApplyAdapter() async {
        let command = RecordingGroupConfigurationCommand()
        let module = GroupConfiguration(commandFacade: command)
        module.applySnapshots([makeSnapshot()])

        module.edit(
            sourceId: "alpha",
            scope: .global,
            intent: .setSkill(identifier: "alpha-b", enabled: true)
        )

        await waitUntil { await command.calls().count == 1 }
        XCTAssertEqual(
            module.configuration(for: "alpha", scope: .global),
            .init(selectedLeafIds: ["alpha-a", "alpha-b"], enabledTargets: ["codex"])
        )
        XCTAssertEqual(module.state(for: "alpha", scope: .global)?.phase, .saved)
    }

    func testProjectScopeConfigurationIsIndependentFromGlobalConfiguration() {
        let command = RecordingGroupConfigurationCommand()
        let module = GroupConfiguration(commandFacade: command)
        module.applySnapshots([makeSnapshot()])
        module.applyPersistedConfigurations(
            global: [:],
            projects: ["repo-a": ["alpha": .init(selectedLeafIds: ["alpha-b"], enabledTargets: ["cursor"])] ]
        )

        XCTAssertEqual(
            module.configuration(for: "alpha", scope: .global),
            .init(selectedLeafIds: ["alpha-a"], enabledTargets: ["codex"])
        )
        XCTAssertEqual(
            module.configuration(for: "alpha", scope: .project("repo-a")),
            .init(selectedLeafIds: ["alpha-b"], enabledTargets: ["cursor"])
        )
    }

    private func makeSnapshot() -> GroupConfiguration.SourceSnapshot {
        GroupConfiguration.SourceSnapshot(
            sourceId: "alpha",
            ownership: "managed",
            leafs: [
                .init(id: "alpha-a", linkName: "alpha-a"),
                .init(id: "alpha-b", linkName: "alpha-b"),
            ],
            selectedLeafIds: ["alpha-a"],
            enabledTargets: ["codex"],
            targetLeafIdsByTarget: ["codex": ["alpha-a"]]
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
        let selectedLeafIds: [String]
        let enabledTargets: [String]
    }

    var calls: [Call] = []

    func apply(selectedLeafIds: [String], enabledTargets: [String]) -> BridgeResponse {
        calls.append(Call(selectedLeafIds: selectedLeafIds, enabledTargets: enabledTargets))
        return .configurationSuccess(selectedLeafIds: selectedLeafIds, enabledTargets: enabledTargets)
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
        await store.apply(selectedLeafIds: selectedLeafIds, enabledTargets: enabledTargets)
    }

    func calls() async -> [GroupConfigurationCommandStore.Call] {
        await store.calls
    }
}

private extension BridgeResponse {
    static func configurationSuccess(selectedLeafIds: [String], enabledTargets: [String]) -> BridgeResponse {
        BridgeResponse(
            protocolVersion: "1.0",
            requestId: "test",
            command: .apply,
            ok: true,
            data: AnyCodable([
                "selectedLeafIds": selectedLeafIds,
                "enabledTargets": enabledTargets,
            ]),
            warnings: [],
            errors: []
        )
    }
}
