import Foundation
import AppKit
import XCTest
import Darwin
import SwiftUI

@testable import SkillFlowDesktop

@MainActor
final class WorkflowCoverageTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: "desktop.pinnedSourceIds")
        UserDefaults.standard.removeObject(forKey: "desktop.pinnedSourceIds.migratedToRuntimePreferences")
        UserDefaults.standard.set(DesktopLanguage.en.rawValue, forKey: DesktopLanguage.storageKey)
    }

    func testDismissToastIgnoresStaleIdentifier() {
        let model = MainViewModel(bridgeClient: BridgeClient())
        let firstToast = ToastState(style: .success, message: "First")
        let secondToast = ToastState(style: .error, message: "Second")

        model.toast = firstToast
        model.toast = secondToast

        model.dismissToast(id: firstToast.id)

        XCTAssertEqual(model.toast, secondToast)

        model.dismissToast(id: secondToast.id)

        XCTAssertNil(model.toast)
    }

    func testPinPersistsAcrossRelaunch() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()

        await model.togglePinned(sourceId: "alpha")

        XCTAssertEqual(model.pinnedSourceIds, ["alpha"])

        let relaunched = try await fixture.makeModel()
        XCTAssertEqual(relaunched.pinnedSourceIds, ["alpha"])
    }

    func testUnpinPersistsAcrossRelaunch() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.pinnedSourceIds = ["alpha"]
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        XCTAssertEqual(model.pinnedSourceIds, ["alpha"])

        await model.togglePinned(sourceId: "alpha")

        XCTAssertEqual(model.pinnedSourceIds, [])

        let relaunched = try await fixture.makeModel()
        XCTAssertEqual(relaunched.pinnedSourceIds, [])
    }

    func testPinnedSourceMigrationRunsOnlyOnce() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)
        UserDefaults.standard.set(["beta"], forKey: "desktop.pinnedSourceIds")

        let migrated = try await fixture.makeModel()
        XCTAssertEqual(migrated.pinnedSourceIds, ["beta"])
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "desktop.pinnedSourceIds.migratedToRuntimePreferences"))
        XCTAssertNil(UserDefaults.standard.stringArray(forKey: "desktop.pinnedSourceIds"))

        UserDefaults.standard.set(["alpha"], forKey: "desktop.pinnedSourceIds")

        let relaunched = try await fixture.makeModel()
        XCTAssertEqual(relaunched.pinnedSourceIds, ["beta"])
    }

    func testDeleteSourceRemovesPinnedStateAndReturnsHomeWhenDetailIsDeleted() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.pinnedSourceIds = ["alpha"]
        try fixture.reset(state: state)

        let runtime = DesktopRuntime()
        let container = DesktopAppContainer(runtime: runtime)
        let model = container.mainViewModel
        runtime.state.view.currentRoute = .detail(sourceId: "alpha")
        await Task.yield()
        await Task.yield()
        runtime.state.view.currentRoute = .home

        await model.deleteSource(sourceId: "alpha")
        await Task.yield()
        await Task.yield()

        XCTAssertEqual(model.currentRoute, .home)
        XCTAssertEqual(runtime.state.view.currentRoute, .home)
        XCTAssertEqual(model.selectedGroupId, "beta")
        XCTAssertEqual(model.pinnedSourceIds, [])
        XCTAssertFalse(model.sourceIds.contains("alpha"))

        let uninstallRequests = fixture.loggedRequests().filter { $0.command == "uninstall" }
        XCTAssertEqual(uninstallRequests.count, 1)
    }

    func testUpdateCurrentGroupUsesSelectedSourceId() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()
        await model.selectSource("beta")

        await model.updateCurrentGroup()

        let updateRequests = fixture.loggedRequests().filter { $0.command == "update" }
        XCTAssertEqual(updateRequests.count, 1)
        XCTAssertEqual(updateRequests.first?.payload?["sourceIds"]?.value as? [String], ["beta"])
    }

    func testUpdateCurrentGroupWithoutSelectionSkipsMutationRequest() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()
        model.selectedSourceId = nil

        await model.updateCurrentGroup()

        let updateRequests = fixture.loggedRequests().filter { $0.command == "update" }
        XCTAssertTrue(updateRequests.isEmpty)
        XCTAssertEqual(model.toast?.style, .error)
    }

    func testBootstrapUsesBootstrapPayloadWithoutImmediateListOrDoctor() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = MainViewModel(bridgeClient: BridgeClient())
        await model.bootstrap()

        XCTAssertEqual(model.selectedGroupId, "alpha")
        XCTAssertEqual(model.sourceIds, ["alpha", "beta"])

        let commands = fixture.loggedRequests().map(\.command)
        XCTAssertEqual(Array(commands.prefix(2)), ["migrate-state", "bootstrap"])
        XCTAssertFalse(commands.contains("list"))
        XCTAssertFalse(commands.contains("doctor"))
    }

    func testHomeBootstrapsRecentProjectScopesFromBridgeState() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baselineWithRecentProjects)

        let model = try await fixture.makeModel()

        XCTAssertEqual(model.recentProjectScopes.map(\.projectId), ["repo-a", "repo-b"])
        XCTAssertEqual(model.selectedProjectScope, .global)
    }

    func testRecentProjectScopesSurviveDesktopRestartWithTheCompleteList() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.recentProjects = (0..<12).map { index in
            TestFixture.RecentProjectState(
                projectId: "repo-\(index)",
                title: "Repo \(index)",
                lastActivityAt: "2026-04-\(String(format: "%02d", index + 1))T12:00:00.000Z",
                tools: ["codex"]
            )
        }
        try fixture.reset(state: state)

        let firstLaunch = try await fixture.makeModel()
        let secondLaunch = try await fixture.makeModel()

        XCTAssertEqual(firstLaunch.recentProjectScopes.count, 12)
        XCTAssertEqual(secondLaunch.recentProjectScopes.count, 12)
        XCTAssertEqual(secondLaunch.recentProjectScopes.last?.projectId, "repo-11")
    }

    func testDetailFetchUsesCurrentProjectScope() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baselineWithRecentProjects)

        let model = try await fixture.makeModel()

        await model.selectProjectScope(.project("repo-a"))
        await model.selectSource("alpha")

        let inspectRequests = fixture.loggedRequests().filter { $0.command == "inspect" }
        let lastScope = inspectRequests.last?.payload?["scope"]?.value as? [String: Any]
        XCTAssertEqual(lastScope?["kind"] as? String, "project")
        XCTAssertEqual(lastScope?["projectId"] as? String, "repo-a")
    }

    func testHomeBootstrapProjectsBridgeSourceIdsIntoFoundationState() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let runtime = DesktopRuntime()
        let container = DesktopAppContainer(runtime: runtime)
        let hostingController = NSHostingController(rootView: container.homeContainer.makeView())
        let window = NSWindow(contentViewController: hostingController)
        window.makeKeyAndOrderFront(nil)

        await waitForCondition(timeoutNanoseconds: 3_000_000_000) {
            self.bootstrapRequestCount(in: fixture) == 1
                && runtime.state.workspace.sourceIds == ["alpha", "beta"]
                && runtime.state.view.selectedSourceId == "alpha"
        }

        container.mainViewModel.sourceIds = ["gamma"]
        container.mainViewModel.selectedSourceId = "gamma"

        await waitForCondition(timeoutNanoseconds: 3_000_000_000) {
            self.bootstrapRequestCount(in: fixture) == 1
                && runtime.state.workspace.sourceIds == ["gamma"]
                && runtime.state.view.selectedSourceId == "gamma"
                && container.homeContainer.viewModel.sourceIds == ["gamma"]
        }

        window.close()

        XCTAssertEqual(self.bootstrapRequestCount(in: fixture), 1)
    }

    func testRenderedDetailRouteHydratesThroughDetailScreenOncePerEntry() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let runtime = DesktopRuntime()
        let container = DesktopAppContainer(runtime: runtime)
        let hostingController = NSHostingController(rootView: container.homeContainer.makeView())
        let window = NSWindow(contentViewController: hostingController)
        window.makeKeyAndOrderFront(nil)

        await waitForCondition(timeoutNanoseconds: 3_000_000_000) {
            self.bootstrapRequestCount(in: fixture) == 1
        }

        XCTAssertEqual(self.inspectRequestCount(in: fixture, sourceId: "alpha"), 0)
        XCTAssertEqual(self.inspectEnrichmentRequestCount(in: fixture, sourceId: "alpha"), 0)

        container.navigation.showDetail("alpha")

        await waitForCondition(timeoutNanoseconds: 3_000_000_000) {
            self.inspectRequestCount(in: fixture, sourceId: "alpha") == 1
                && self.inspectEnrichmentRequestCount(in: fixture, sourceId: "alpha") == 1
                && container.mainViewModel.hasFreshDetailProjection(for: "alpha")
        }

        try await Task.sleep(nanoseconds: 150_000_000)
        window.close()

        XCTAssertEqual(self.inspectRequestCount(in: fixture, sourceId: "alpha"), 1)
        XCTAssertEqual(self.inspectEnrichmentRequestCount(in: fixture, sourceId: "alpha"), 1)
    }

    func testPinnedWriteFailureRollsBack() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.pinFailures = [
            "alpha": [
                "Shared preferences unavailable."
            ]
        ]
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()

        await model.togglePinned(sourceId: "alpha")

        XCTAssertEqual(model.pinnedSourceIds, [])
        XCTAssertEqual(model.toast?.style, .error)
        XCTAssertEqual(
            model.toast?.message,
            L10n.string("toast.issue.generic", locale: Locale(identifier: "en"), arguments: ["599"])
        )

        let pinRequests = fixture.loggedRequests().filter { $0.command == "toggle-pin" }
        XCTAssertEqual(pinRequests.count, 1)
        XCTAssertEqual(pinRequests.first?.payload?["sourceId"]?.value as? String, "alpha")
    }

    func testUpdateSourceUsesExplicitSourceIdAndClearsBusyState() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()

        await model.updateSource("alpha")

        let updateRequests = fixture.loggedRequests().filter { $0.command == "update" }
        XCTAssertEqual(updateRequests.count, 1)
        XCTAssertEqual(updateRequests.first?.payload?["sourceIds"]?.value as? [String], ["alpha"])
        XCTAssertFalse(model.isUpdatingSource("alpha"))
        XCTAssertEqual(model.toast?.style, .success)
        XCTAssertEqual(model.toast?.message, "Updated 1 group.")
    }

    func testUpdateAllGroupsFromHomeUpdatesEverySourceAndClearsBusyState() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()
        let doctorCountBeforeUpdate = fixture.loggedRequests().filter { $0.command == "doctor" }.count

        await model.updateAllGroupsFromHome()

        let updateRequests = fixture.loggedRequests().filter { $0.command == "update" }
        XCTAssertEqual(updateRequests.count, 1)
        XCTAssertEqual(updateRequests.first?.payload?["sourceIds"]?.value as? [String], ["alpha", "beta"])
        XCTAssertFalse(model.isUpdatingSource("alpha"))
        XCTAssertFalse(model.isUpdatingSource("beta"))
        XCTAssertEqual(model.toast?.style, .success)
        XCTAssertEqual(model.toast?.message, "Updated 2 groups.")
        XCTAssertEqual(
            fixture.loggedRequests().filter { $0.command == "doctor" }.count,
            doctorCountBeforeUpdate
        )
    }

    func testUpdateFallsBackToListAndDoctorWhenMutationWorkspaceIsMissing() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.omitMutationWorkspace = true
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        let requestsBeforeUpdate = fixture.loggedRequests()

        await model.updateSource("alpha")

        let requestsAfterUpdate = fixture.loggedRequests()
        XCTAssertEqual(
            requestsAfterUpdate.filter { $0.command == "list" }.count,
            requestsBeforeUpdate.filter { $0.command == "list" }.count + 1
        )
        XCTAssertEqual(
            requestsAfterUpdate.filter { $0.command == "doctor" }.count,
            requestsBeforeUpdate.filter { $0.command == "doctor" }.count + 1
        )
    }

    func testUpdateFallbackAppliesRecentProjectsFromRefreshedList() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.omitMutationWorkspace = true
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()

        state.recentProjects = [
            TestFixture.RecentProjectState(
                projectId: "repo-after-update",
                title: "Repo After Update",
                lastActivityAt: "2026-04-01T12:00:00.000Z",
                tools: ["codex"]
            )
        ]
        try fixture.reset(state: state)

        await model.updateSource("alpha")

        XCTAssertEqual(model.recentProjectScopes.map(\.projectId), ["repo-after-update"])
    }

    func testImportPageLoadsRecommendationsAndPreview() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()
        model.requestPage(.importPage)

        await model.loadImportPageIfNeeded()

        let expectedRecommendationIds = ImportRecommendationLoader.load().map { entry in
            entry.canonicalRepo.replacingOccurrences(of: "/", with: "-")
        }
        XCTAssertEqual(model.importSearchPhase, .ready)
        XCTAssertEqual(model.importSubmittedQuery, "")
        XCTAssertEqual(model.importDisplayGroups.map(\.id), expectedRecommendationIds)

        await model.previewImportGroupIfNeeded("anthropics-skills")

        let previewed = model.importDisplayGroups.first(where: { $0.id == "anthropics-skills" })
        XCTAssertEqual(previewed?.previewPhase, .ready)
        XCTAssertEqual(previewed?.skills.map(\.id), ["research", "debugging"])
        XCTAssertEqual(previewed?.skills.filter(\.selectedByDefault).map(\.id), ["research", "debugging"])
        XCTAssertEqual(previewed?.targets.map(\.id), ["claude-code", "cursor"])
        XCTAssertEqual(previewed?.targets.filter(\.selectedByDefault).map(\.id), [])
        XCTAssertEqual(previewed?.snapshot?.owner.slug, "anthropics")
        XCTAssertEqual(previewed?.snapshot?.repoStars, 406)
        XCTAssertEqual(previewed?.snapshot?.trust?.labels, ["Official", "Trending"])
        XCTAssertEqual(previewed?.matchedSkills, [])
        XCTAssertNil(previewed?.preparationId)
        XCTAssertNil(previewed?.preparationStatus)

        let requests = fixture.loggedRequests().map(\.command)
        XCTAssertFalse(requests.contains("search-import-groups"))
        XCTAssertTrue(requests.contains("preview-import-source"))
        XCTAssertFalse(requests.contains("prepare-import-source"))
    }

    func testImportPageShowsCachedSnapshotSkillsBeforePreviewRuns() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()
        model.requestPage(.importPage)

        await model.loadImportPageIfNeeded()

        let cached = model.importDisplayGroups.first(where: { $0.id == "anthropics-skills" })
        XCTAssertEqual(cached?.skills.map(\.id), [])
        XCTAssertEqual(cached?.previewPhase, .idle)
        XCTAssertFalse(fixture.loggedRequests().contains(where: { $0.command == "preview-import-source" }))
    }

    func testImportPageContainerSnapshotUsesFlatCardContentForRecommendations() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let runtime = DesktopRuntime()
        let container = DesktopAppContainer(runtime: runtime)
        runtime.state.view.currentRoute = .importPage

        await container.mainViewModel.loadImportPageIfNeeded()

        let expectedRecommendationIds = ImportRecommendationLoader.load().map { entry in
            entry.canonicalRepo.replacingOccurrences(of: "/", with: "-")
        }

        XCTAssertEqual(
            container.importContainer.snapshot(locale: Locale(identifier: "en"))?.content.map(\.id),
            expectedRecommendationIds
        )
    }

    func testImportPageMarksRecommendationAsInstalledWhenExistingSourceUsesGitHubLocator() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["anthropic-github"] = TestFixture.SourceState(
            displayName: "Anthropic Skills",
            locator: "https://github.com/anthropic/skills.git",
            kind: "git",
            canonicalRepo: nil,
            leafIds: ["research"],
            selectedLeafIds: ["research"],
            enabledTargets: ["claude-code"]
        )
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        model.requestPage(.importPage)

        await model.loadImportPageIfNeeded()

        let recommended = model.recommendedImportGroups.first(where: { $0.canonicalRepo == "anthropics/skills" })
        XCTAssertEqual(recommended?.isInstalledLocally, true)
    }

    func testImportPageMarksRecommendationAsInstalledWhenExistingSourceUsesGitHubLocatorWithTrailingSlash() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["garrytan-gstack"] = TestFixture.SourceState(
            displayName: "gstack",
            locator: "https://github.com/garrytan/gstack/",
            kind: "git",
            canonicalRepo: nil,
            leafIds: ["review"],
            selectedLeafIds: ["review"],
            enabledTargets: ["claude-code"]
        )
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        model.requestPage(.importPage)

        await model.loadImportPageIfNeeded()

        let recommended = model.recommendedImportGroups.first(where: { $0.canonicalRepo == "garrytan/gstack" })
        XCTAssertEqual(recommended?.isInstalledLocally, true)
    }

    func testImportPageClearsInstalledStateAfterDeletingRecommendedSource() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["anthropic-github"] = TestFixture.SourceState(
            displayName: "Anthropic Skills",
            locator: "https://github.com/anthropic/skills.git",
            kind: "git",
            canonicalRepo: nil,
            leafIds: ["research"],
            selectedLeafIds: ["research"],
            enabledTargets: ["claude-code"]
        )
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        model.requestPage(.importPage)

        await model.loadImportPageIfNeeded()
        XCTAssertEqual(
            model.recommendedImportGroups.first(where: { $0.canonicalRepo == "anthropics/skills" })?.isInstalledLocally,
            true
        )

        await model.deleteSource(sourceId: "anthropic-github")

        XCTAssertEqual(
            model.recommendedImportGroups.first(where: { $0.canonicalRepo == "anthropics/skills" })?.isInstalledLocally,
            false
        )
    }

    func testImportPageSearchReturnsExactGroup() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()

        await model.submitImportSearch("https://github.com/anthropic/skills.git")

        XCTAssertEqual(model.importSearchPhase, .ready)
        XCTAssertEqual(model.importSubmittedQuery, "https://github.com/anthropic/skills.git")
        XCTAssertEqual(model.importDisplayGroups.map(\.canonicalRepo), ["anthropics/skills"])
    }

    func testImportPageImportSucceedsAndStaysOnImportPage() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let runtime = DesktopRuntime()
        let container = DesktopAppContainer(runtime: runtime)
        let model = container.mainViewModel
        runtime.state.view.currentRoute = .importPage
        await model.loadImportPageIfNeeded()
        await model.previewImportGroupIfNeeded("anthropics-skills")

        let card = try XCTUnwrap(model.importDisplayGroups.first(where: { $0.id == "anthropics-skills" }))
        XCTAssertEqual(card.locator, "anthropics/skills")
        let doctorCountBeforeImport = fixture.loggedRequests().filter { $0.command == "doctor" }.count

        await model.importImportGroup(
            groupId: "anthropics-skills",
            locator: card.locator,
            selectedSkills: [.repoPath("research")],
            enabledTargets: ["cursor"]
        )
        await waitForCondition(timeoutNanoseconds: 3_000_000_000) {
            model.sourceIds.contains("anthropics-skills")
                && model.recommendedImportGroups.first(where: { $0.id == "anthropics-skills" })?.isInstalledLocally == true
        }

        XCTAssertEqual(model.currentRoute, .importPage)
        XCTAssertEqual(runtime.state.view.currentRoute, .importPage)
        XCTAssertTrue(model.sourceIds.contains("anthropics-skills"))
        XCTAssertTrue(model.recommendedImportGroups.contains(where: { $0.id == "anthropics-skills" }))
        XCTAssertEqual(
            model.recommendedImportGroups.first(where: { $0.id == "anthropics-skills" })?.isInstalledLocally,
            true
        )
        XCTAssertEqual(model.toast?.style, .success)
        XCTAssertEqual(model.toast?.message, "Imported source.")

        let importRequests = fixture.loggedRequests().filter { $0.command == "import-source" }
        XCTAssertEqual(importRequests.count, 0)
        let prepareRequests = fixture.loggedRequests().filter { $0.command == "prepare-import-source" }
        XCTAssertEqual(prepareRequests.count, 1)
        let commitRequests = fixture.loggedRequests().filter { $0.command == "commit-import-source" }
        XCTAssertEqual(commitRequests.count, 1)
        XCTAssertEqual(prepareRequests.first?.payload?["locator"]?.value as? String, "anthropics/skills")
        XCTAssertEqual(commitRequests.first?.payload?["preparationId"]?.value as? String, "prep-anthropics-skills")
        let draft = commitRequests.first?.payload?["draft"]?.value as? [String: Any]
        XCTAssertEqual(draft?["skillSelectionMode"] as? String, "selected")
        let selectedSkills = draft?["selectedSkills"] as? [[String: Any]]
        XCTAssertEqual(selectedSkills?.first?["uiId"] as? String, "research")
        XCTAssertEqual((selectedSkills?.first?["selector"] as? [String: Any])?["kind"] as? String, "repoPath")
        XCTAssertEqual((selectedSkills?.first?["selector"] as? [String: Any])?["path"] as? String, "research")
        XCTAssertNil(draft?["selectedSkillIds"])
        XCTAssertEqual(draft?["enabledTargets"] as? [String], ["cursor"])
        XCTAssertEqual(
            fixture.loggedRequests().filter { $0.command == "doctor" }.count,
            doctorCountBeforeImport
        )
    }

    func testImportPageSearchResultMarksImportedGroupAsInstalledWithoutOpeningDetail() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let runtime = DesktopRuntime()
        let container = DesktopAppContainer(runtime: runtime)
        let model = container.mainViewModel
        runtime.state.view.currentRoute = .importPage

        await model.submitImportSearch("https://github.com/anthropic/skills.git")
        let group = try XCTUnwrap(model.importDisplayGroups.first(where: { $0.canonicalRepo == "anthropics/skills" }))

        let importTask = Task {
            await model.importImportGroup(
                groupId: group.id,
                locator: group.locator,
                selectedSkills: [.repoPath("research")],
                enabledTargets: []
            )
        }
        runtime.state.view.currentRoute = .home
        await importTask.value

        await waitForCondition(timeoutNanoseconds: 3_000_000_000) {
            model.sourceIds.contains("anthropics-skills")
                && model.searchImportGroups.first(where: { $0.canonicalRepo == "anthropics/skills" })?.isInstalledLocally == true
        }
        await Task.yield()
        await Task.yield()

        XCTAssertEqual(model.currentRoute, .home)
        XCTAssertEqual(runtime.state.view.currentRoute, .home)
        XCTAssertEqual(
            model.searchImportGroups.first(where: { $0.canonicalRepo == "anthropics/skills" })?.isInstalledLocally,
            true
        )
    }

    func testImportPageImportFailureDoesNotLeaveGhostSource() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.importFailures = ["anthropic/skills": "provider_request_failed"]
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        await model.loadImportPageIfNeeded()

        await model.importImportGroup(
            groupId: "anthropics-skills",
            locator: "anthropic/skills",
            selectedSkills: [.repoPath("research")],
            enabledTargets: []
        )

        XCTAssertFalse(model.sourceIds.contains("anthropics-skills"))
        XCTAssertEqual(model.currentRoute, .home)
        XCTAssertEqual(model.toast?.style, .error)
        XCTAssertEqual(model.toast?.message, "Import failed: unable to read this source. Try again later. Issue code: 205.")
        XCTAssertTrue(model.recommendedImportGroups.contains(where: { $0.id == "anthropics-skills" }))
    }

    func testImportPageShowsActionableSkillNotFoundFailureToast() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.importFailures = ["anthropics/skills": "ADD_SKILL_NOT_FOUND"]
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        await model.loadImportPageIfNeeded()

        await model.importImportGroup(
            groupId: "anthropics-skills",
            locator: "anthropics/skills",
            selectedSkills: [.repoPath("skills-main/skills/frontend-design")],
            enabledTargets: []
        )

        XCTAssertFalse(model.sourceIds.contains("anthropics-skills"))
        XCTAssertEqual(model.toast?.style, .error)
        let toastMessage = try XCTUnwrap(model.toast?.message)
        XCTAssertTrue(toastMessage.contains("Issue code: 104"))
        XCTAssertFalse(toastMessage.contains("ADD_SKILL_NOT_FOUND"))
    }

    func testV120WorkflowCoverage() async throws {
        let fixture = try TestFixture.install()

        try fixture.reset(state: .baseline)

        try await verifyGroupSelectionIsImmediate(using: fixture)

        try fixture.reset(state: .baseline)

        try await verifyAgentToggleWritesImmediately(using: fixture)

        try fixture.reset(state: .baseline)

        try await verifySkillToggleWritesImmediately(using: fixture)

        try fixture.reset(state: .baseline)

        try await verifyDetectedTargetsDefault(using: fixture)

        try fixture.reset(state: .failureBaseline)

        try await verifyApplyFailureRollsBack(using: fixture)

    }

    private func verifyGroupSelectionIsImmediate(using fixture: TestFixture) async throws {
        let model = try await fixture.makeModel()
        XCTAssertEqual(model.selectedGroupId, "alpha")
        XCTAssertEqual(model.visibleTargets.map(\.id), ["claude-code", "cursor"])

        await model.selectSource("beta")

        XCTAssertEqual(model.selectedGroupId, "beta")
        XCTAssertEqual(fixture.loggedRequests().filter { $0.command == "apply" }.count, 0)
    }

    private func verifyAgentToggleWritesImmediately(using fixture: TestFixture) async throws {
        let model = try await fixture.makeModel()
        let before = fixture.loggedRequests().count

        await model.setTargetEnabled("claude-code", enabled: false)

        let targetEnabled = model.isTargetEnabled("claude-code")
        XCTAssertFalse(targetEnabled)
        XCTAssertGreaterThan(fixture.loggedRequests().count, before)
        let applyRequests = fixture.loggedRequests().filter { $0.command == "apply" }
        XCTAssertEqual(applyRequests.count, 1)
        XCTAssertEqual(applyRequests.first?.payload?["sourceId"]?.value as? String, "alpha")
        let draft = applyRequests.first?.payload?["draft"]?.value as? [String: Any]
        XCTAssertEqual(draft?["enabledTargets"] as? [String], [])
        XCTAssertEqual(model.saveState(for: "alpha").phase, .saved)
        XCTAssertEqual(model.toast?.style, .neutral)
    }

    private func verifySkillToggleWritesImmediately(using fixture: TestFixture) async throws {
        let model = try await fixture.makeModel()

        await model.setSkillEnabled("alpha-leaf-1", enabled: false)

        let applyRequests = fixture.loggedRequests().filter { $0.command == "apply" }
        XCTAssertEqual(applyRequests.count, 1)
        XCTAssertFalse(model.isSkillEnabled("alpha-leaf-1"))
        let draft = applyRequests.first?.payload?["draft"]?.value as? [String: Any]
        XCTAssertEqual(draft?["selectedLeafIds"] as? [String], [])
        XCTAssertEqual(model.saveState(for: "alpha").phase, .saved)
        XCTAssertEqual(model.toast?.style, .neutral)
    }

    private func verifyDetectedTargetsDefault(using fixture: TestFixture) async throws {
        let model = try await fixture.makeModel()

        let detectedTargets = model.visibleTargets.map(\.id)
        XCTAssertEqual(
            detectedTargets,
            ["claude-code", "cursor"]
        )
    }

    private func verifyApplyFailureRollsBack(using fixture: TestFixture) async throws {
        let model = try await fixture.makeModel()

        await model.setTargetEnabled("claude-code", enabled: false)

        XCTAssertFalse(model.isTargetEnabled("claude-code"))
        XCTAssertEqual(model.saveState(for: "alpha").phase, .failed)
        XCTAssertEqual(model.saveState(for: "alpha").detail, "Primary cause: missing leaf mapping")
        XCTAssertEqual(model.toast?.style, .error)

        let applyRequests = fixture.loggedRequests().filter { $0.command == "apply" }
        XCTAssertEqual(applyRequests.count, 1)
        XCTAssertEqual(applyRequests.first?.payload?["sourceId"]?.value as? String, "alpha")
    }

    func waitForCondition(
        timeoutNanoseconds: UInt64,
        pollIntervalNanoseconds: UInt64 = 20_000_000,
        _ condition: @escaping () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(TimeInterval(timeoutNanoseconds) / 1_000_000_000)
        while Date() < deadline {
            if condition() {
                return
            }
            try? await Task.sleep(nanoseconds: pollIntervalNanoseconds)
        }
        XCTFail("Timed out waiting for condition")
    }

    private func bootstrapRequestCount(in fixture: TestFixture) -> Int {
        fixture.loggedRequests().filter { $0.command == "bootstrap" }.count
    }

    private func inspectRequestCount(in fixture: TestFixture, sourceId: String) -> Int {
        fixture.loggedRequests().filter {
            $0.command == "inspect" && $0.payload?["sourceId"]?.value as? String == sourceId
        }.count
    }

    private func inspectEnrichmentRequestCount(in fixture: TestFixture, sourceId: String) -> Int {
        fixture.loggedRequests().filter {
            $0.command == "inspect-enrichment" && $0.payload?["sourceId"]?.value as? String == sourceId
        }.count
    }

}

@MainActor
private struct TestFixture {
    struct ImportSkillState: Codable, Equatable {
        var id: String
        var title: String
        var summary: String
    }

    struct ImportGroupState: Codable, Equatable {
        var id: String
        var title: String
        var locator: String
        var canonicalRepo: String
        var aliases: [String]
        var summary: String
        var totalInstalls: Int
        var starCount: Int
        var skillCount: Int
        var matchedSkillNames: [String]
        var skills: [ImportSkillState]
        var targets: [String]
    }

    struct SourceState: Codable, Equatable {
        var displayName: String?
        var locator: String?
        var kind: String?
        var canonicalRepo: String?
        var leafIds: [String]
        var selectedLeafIds: [String]
        var enabledTargets: [String]
    }

    struct RecentProjectState: Codable, Equatable {
        var projectId: String
        var title: String
        var lastActivityAt: String
        var tools: [String]
    }

    struct State: Codable, Equatable {
        var availableTargets: [String]
        var sources: [String: SourceState]
        var applyFailures: [String: [String]]
        var pinnedSourceIds: [String]
        var selectedProjectScope: String?
        var pinFailures: [String: [String]]
        var recentProjects: [RecentProjectState]
        var importGroups: [ImportGroupState]
        var importFailures: [String: String]
        var omitMutationWorkspace = false

        static let baseline = State(
            availableTargets: ["claude-code", "cursor"],
            sources: [
                "alpha": SourceState(
                    displayName: "alpha",
                    locator: "acme/alpha",
                    kind: "git",
                    canonicalRepo: "acme/alpha",
                    leafIds: ["alpha-leaf-1"],
                    selectedLeafIds: ["alpha-leaf-1"],
                    enabledTargets: ["claude-code"]
                ),
                "beta": SourceState(
                    displayName: "beta",
                    locator: "acme/beta",
                    kind: "git",
                    canonicalRepo: "acme/beta",
                    leafIds: ["beta-leaf-1"],
                    selectedLeafIds: ["beta-leaf-1"],
                    enabledTargets: ["cursor"]
                )
            ],
            applyFailures: [:],
            pinnedSourceIds: [],
            selectedProjectScope: nil,
            pinFailures: [:],
            recentProjects: [],
            importGroups: [
                ImportGroupState(
                    id: "anthropics-skills",
                    title: "Anthropic Skills",
                    locator: "anthropics/skills",
                    canonicalRepo: "anthropics/skills",
                    aliases: [
                        "anthropic/skills",
                        "anthropics/skills",
                        "https://github.com/anthropics/skills",
                        "https://github.com/anthropics/skills.git",
                        "git@github.com:anthropics/skills.git",
                    ],
                    summary: "Official Anthropic skill collection.",
                    totalInstalls: 735100,
                    starCount: 406,
                    skillCount: 18,
                    matchedSkillNames: [],
                    skills: [
                        ImportSkillState(id: "research", title: "research", summary: "Research workflows."),
                        ImportSkillState(id: "debugging", title: "debugging", summary: "Debugging workflows."),
                    ],
                    targets: ["claude-code", "cursor"]
                ),
                ImportGroupState(
                    id: "garrytan-gstack",
                    title: "Gstack Skills",
                    locator: "garrytan/gstack",
                    canonicalRepo: "garrytan/gstack",
                    aliases: [
                        "garrytan/gstack",
                        "https://github.com/garrytan/gstack",
                    ],
                    summary: "Workflow and review skills.",
                    totalInstalls: 12300,
                    starCount: 88,
                    skillCount: 4,
                    matchedSkillNames: [],
                    skills: [
                        ImportSkillState(id: "review", title: "review", summary: "Review workflow."),
                        ImportSkillState(id: "qa", title: "qa", summary: "QA workflow."),
                    ],
                    targets: ["claude-code", "cursor"]
                ),
            ],
            importFailures: [:]
        )

        static let failureBaseline = State(
            availableTargets: ["claude-code", "cursor"],
            sources: [
                "alpha": SourceState(
                    leafIds: ["alpha-leaf-1"],
                    selectedLeafIds: ["alpha-leaf-1"],
                    enabledTargets: ["claude-code"]
                ),
                "beta": SourceState(
                    leafIds: ["beta-leaf-1"],
                    selectedLeafIds: ["beta-leaf-1"],
                    enabledTargets: ["cursor"]
                )
            ],
            applyFailures: [
                "alpha": [
                    "Primary cause: missing leaf mapping",
                    "Secondary cause: stale target state"
                ]
            ],
            pinnedSourceIds: [],
            selectedProjectScope: nil,
            pinFailures: [:],
            recentProjects: [],
            importGroups: baseline.importGroups,
            importFailures: [:]
        )

        static let baselineWithRecentProjects = State(
            availableTargets: baseline.availableTargets,
            sources: baseline.sources,
            applyFailures: baseline.applyFailures,
            pinnedSourceIds: baseline.pinnedSourceIds,
            selectedProjectScope: nil,
            pinFailures: baseline.pinFailures,
            recentProjects: [
                RecentProjectState(
                    projectId: "repo-a",
                    title: "Repo A",
                    lastActivityAt: "2026-03-31T10:00:00.000Z",
                    tools: ["codex"]
                ),
                RecentProjectState(
                    projectId: "repo-b",
                    title: "Repo B",
                    lastActivityAt: "2026-03-30T09:00:00.000Z",
                    tools: ["claude-code"]
                )
            ],
            importGroups: baseline.importGroups,
            importFailures: baseline.importFailures
        )

        static let baselineWithoutRecentProjects = State(
            availableTargets: baseline.availableTargets,
            sources: baseline.sources,
            applyFailures: baseline.applyFailures,
            pinnedSourceIds: baseline.pinnedSourceIds,
            selectedProjectScope: nil,
            pinFailures: baseline.pinFailures,
            recentProjects: [],
            importGroups: baseline.importGroups,
            importFailures: baseline.importFailures
        )
    }

    struct LoggedRequest: Codable {
        let command: String
        let payload: [String: AnyJSON]?
    }

    struct AnyJSON: Codable {
        let value: Any

        init(_ value: Any) {
            self.value = value
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let boolValue = try? container.decode(Bool.self) {
                value = boolValue
            } else if let intValue = try? container.decode(Int.self) {
                value = intValue
            } else if let doubleValue = try? container.decode(Double.self) {
                value = doubleValue
            } else if let stringValue = try? container.decode(String.self) {
                value = stringValue
            } else if let arrayValue = try? container.decode([AnyJSON].self) {
                value = arrayValue.map(\.value)
            } else if let dictionaryValue = try? container.decode([String: AnyJSON].self) {
                value = dictionaryValue.mapValues(\.value)
            } else if container.decodeNil() {
                value = NSNull()
            } else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch value {
            case let boolValue as Bool:
                try container.encode(boolValue)
            case let intValue as Int:
                try container.encode(intValue)
            case let doubleValue as Double:
                try container.encode(doubleValue)
            case let stringValue as String:
                try container.encode(stringValue)
            case let arrayValue as [Any]:
                try container.encode(arrayValue.map(AnyJSON.init))
            case let dictionaryValue as [String: Any]:
                try container.encode(dictionaryValue.mapValues(AnyJSON.init))
            case is NSNull:
                try container.encodeNil()
            default:
                try container.encodeNil()
            }
        }
    }

    private let stateURL: URL
    private let logURL: URL

    static func install() throws -> TestFixture {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("skillflow-desktop-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)

        let helperURL = rootURL.appendingPathComponent("bridge-helper.js")
        let stateURL = rootURL.appendingPathComponent("state.json")
        let logURL = rootURL.appendingPathComponent("requests.log")
        let helperScript = Self.helperScriptTemplate
            .replacingOccurrences(of: "__STATE_PATH__", with: jsStringLiteral(stateURL.path))
            .replacingOccurrences(of: "__LOG_PATH__", with: jsStringLiteral(logURL.path))

        try helperScript.write(to: helperURL, atomically: true, encoding: .utf8)
        try Data("".utf8).write(to: logURL)

        setenv("SKILL_FLOW_DESKTOP_HELPER_OVERRIDE", helperURL.path, 1)

        return TestFixture(
            stateURL: stateURL,
            logURL: logURL
        )
    }

    func reset(state: State) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)
        try data.write(to: stateURL)
        try Data("".utf8).write(to: logURL)
    }

    func makeModel() async throws -> MainViewModel {
        let state = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(state)
        await model.bootstrap()
        let loadState = model.loadState
        switch loadState {
        case .ready:
            break
        default:
            XCTFail("Expected model to be ready after bootstrap")
        }
        let selectedGroup = model.selectedGroupId
        XCTAssertEqual(selectedGroup, "alpha")
        await model.selectSource("alpha")
        try await waitForDetailHydration(model, sourceId: "alpha")
        return model
    }

    func waitForDetailHydration(
        _ model: MainViewModel,
        sourceId: String,
        timeoutNanoseconds: UInt64 = 3_000_000_000
    ) async throws {
        let deadline = Date().addingTimeInterval(TimeInterval(timeoutNanoseconds) / 1_000_000_000)
        while Date() < deadline {
            if let detail = model.detailSnapshot(for: sourceId),
               !detail.groupDocuments.isEmpty,
               !detail.fileTree.isEmpty,
               detail.skills.allSatisfy({ !$0.documents.isEmpty }) {
                return
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("Timed out waiting for detail hydration for \(sourceId)")
    }

    func loggedRequests() -> [LoggedRequest] {
        guard let raw = try? String(contentsOf: logURL, encoding: .utf8), !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }

        return raw
            .split(whereSeparator: \.isNewline)
            .compactMap { line in
                guard let data = String(line).data(using: .utf8) else { return nil }
                return try? JSONDecoder().decode(LoggedRequest.self, from: data)
            }
    }

    func waitForSelection(_ model: MainViewModel, expected: String, timeoutNanoseconds: UInt64 = 3_000_000_000) async throws {
        let deadline = Date().addingTimeInterval(TimeInterval(timeoutNanoseconds) / 1_000_000_000)
        var currentSelection = model.selectedGroupId
        while currentSelection != expected && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
            currentSelection = model.selectedGroupId
        }
        XCTAssertEqual(currentSelection, expected)
    }

    private static func jsStringLiteral(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
    }

    private static let helperScriptTemplate = """
    const fs = require('fs');

    const statePath = '__STATE_PATH__';
    const logPath = '__LOG_PATH__';

    function readState() {
      try {
        return JSON.parse(fs.readFileSync(statePath, 'utf8'));
      } catch (error) {
        return {
          availableTargets: [],
          sources: {},
          applyFailures: {},
          importGroups: [],
          importFailures: {}
        };
      }
    }

    function writeState(state) {
      fs.writeFileSync(statePath, JSON.stringify(state, null, 2));
    }

    function logRequest(request) {
      fs.appendFileSync(logPath, JSON.stringify({
        command: request.command,
        payload: request.payload ?? null
      }) + '\\n');
    }

    function sourceDraft(source) {
      return {
        selectedLeafIds: source.selectedLeafIds || [],
        enabledTargets: source.enabledTargets || []
      };
    }

    function normalizeRepo(value) {
      const raw = String(value || '').trim().toLowerCase();
      if (!raw) {
        return '';
      }

      const aliases = {
        'anthropic/skills': 'anthropics/skills'
      };
      const patterns = [
        /^https?:\\/\\/github\\.com\\/([^/\\s]+)\\/([^/\\s]+?)(?:\\.git)?$/i,
        /^git@github\\.com:([^/\\s]+)\\/([^/\\s]+?)(?:\\.git)?$/i,
        /^([^/\\s]+)\\/([^/\\s]+?)(?:\\.git)?$/i
      ];

      for (const pattern of patterns) {
        const match = raw.match(pattern);
        if (!match) {
          continue;
        }
        const repo = `${match[1]}/${match[2]}`.replace(/\\.git$/, '');
        return aliases[repo] || repo;
      }

      return aliases[raw] || raw.replace(/\\.git$/, '');
    }

    function preparationIdFor(value) {
      return `prep-${normalizeRepo(value).replace(/[^a-z0-9]+/g, '-')}`;
    }

    function importFailureForGroup(state, group) {
      if (!state.importFailures || !group) {
        return null;
      }
      const candidates = [group.canonicalRepo, group.locator].concat(group.aliases || []);
      for (const candidate of candidates) {
        const directFailure = state.importFailures[candidate];
        if (directFailure) {
          return directFailure;
        }
        const normalizedFailure = state.importFailures[normalizeRepo(candidate)];
        if (normalizedFailure) {
          return normalizedFailure;
        }
      }
      return null;
    }

    function installedCanonicalRepos(state) {
      return new Set(
        Object.values(state.sources || {})
          .map((source) => normalizeRepo(source.canonicalRepo || source.locator || ''))
          .filter(Boolean)
      );
    }

    function serializeImportGroup(group, installed) {
      return {
        id: group.id,
        title: group.title,
        locator: group.locator,
        canonicalRepo: group.canonicalRepo,
        aliases: group.aliases || [],
        summary: group.summary || '',
        sourceUrl: `https://skills.sh/${group.canonicalRepo}`,
        repoUrl: `https://github.com/${group.canonicalRepo}`,
        starCount: group.starCount || 0,
        totalInstalls: group.totalInstalls || 0,
        skillCount: group.skillCount || ((group.skills || []).length),
        matchedSkillNames: group.matchedSkillNames || [],
        matchedSkills: (group.skills || []).map((skill) => ({
          skillId: skill.id,
          title: skill.title,
          installs: skill.id === 'research' ? 207800 : 52600
        })),
        snapshot: {
          canonicalRepo: group.canonicalRepo,
          aliases: group.aliases || [],
          title: group.title,
          provider: 'skills',
          sourceUrl: `https://skills.sh/${group.canonicalRepo}`,
          repoUrl: `https://github.com/${group.canonicalRepo}`,
          repoLabel: group.canonicalRepo,
          totalInstalls: group.totalInstalls || 0,
          skillCount: group.skillCount || ((group.skills || []).length),
          repoStars: group.starCount || 0,
          forkCount: 11475,
          description: group.summary || '',
          topics: ['agent-skills'],
          language: 'Python',
          defaultBranch: 'main',
          pushedAt: '2026-03-25T15:10:49Z',
          owner: {
            slug: group.canonicalRepo.split('/')[0],
            sourceUrl: `https://skills.sh/${group.canonicalRepo.split('/')[0]}`,
            githubUrl: `https://github.com/${group.canonicalRepo.split('/')[0]}`,
            sourceCount: 11,
            skillCount: 256,
            totalInstalls: 874400
          },
          trust: {
            official: group.id === 'anthropics-skills',
            trending: true
          },
          skills: (group.skills || []).map((skill, index) => ({
            skillId: skill.id,
            title: skill.title,
            installs: index === 0 ? 207800 : 52600,
            weeklyInstalls: index === 0 ? 102000 : 12800,
            summary: skill.summary || ''
          }))
        },
        installed,
        enrichState: { status: 'ready' },
        previewState: { status: 'idle' }
      };
    }

    function buildSummaries(state) {
      return Object.entries(state.sources || {}).map(([sourceId, source]) => {
        const enabledTargets = source.enabledTargets || [];
        const bindingsTargets = {};
        for (const targetId of enabledTargets) {
          bindingsTargets[targetId] = { enabled: true, leafIds: source.selectedLeafIds || [] };
        }
        return {
          source: {
            id: sourceId,
            displayName: source.displayName || sourceId,
            locator: source.locator || '',
            kind: source.kind || 'git'
          },
          leafs: (source.leafIds || []).map((leafId) => ({
            id: leafId,
            name: leafId,
            linkName: leafId
          })),
          bindings: {
            selectedLeafIds: source.selectedLeafIds || [],
            targets: bindingsTargets
          }
        };
      });
    }

    function buildGroupCardEnrichment(state) {
      return Object.fromEntries(Object.entries(state.sources || {}).map(([sourceId, source]) => [
        sourceId,
        {
          sourceMetadata: (() => {
            const status = source.metadataStatus || 'ready';
            const provider = source.metadataProvider || 'clawhub';
            if (status === 'ready') {
              return {
                status: 'ready',
                provider,
                data: {
                  provider,
                  starCount: source.starCount ?? null,
                  totalInstalls: 5045,
                  weeklyInstalls: 4921,
                  downloadCount: 211898,
                  ownerHandle: '@steipete',
                  ownerDisplayName: 'Peter Steinberger'
                }
              };
            }

            return {
              status,
              provider,
              ...(source.metadataReasonCode ? { reasonCode: source.metadataReasonCode } : {}),
              ...(status === 'failed' ? { retryable: true } : {})
            };
          })()
        }
      ]));
    }

    function responseFor(request, ok, data, warnings, errors) {
      return {
        protocolVersion: '1.0',
        requestId: request.requestId || null,
        command: request.command,
        ok,
        data: data === undefined ? null : data,
        warnings: warnings || [],
        errors: errors || []
      };
    }

    function workspaceFor(state) {
      return {
        availableTargets: state.availableTargets || [],
        pinnedSourceIds: state.pinnedSourceIds || [],
        recentProjects: state.recentProjects || [],
        selectedProjectScope: state.selectedProjectScope
          ? { kind: 'project', projectId: state.selectedProjectScope }
          : { kind: 'global' },
        summaries: buildSummaries(state),
        groupCardEnrichmentBySourceId: buildGroupCardEnrichment(state),
        capabilities: { importDraftV2: true },
        initialDrafts: Object.fromEntries(
          Object.entries(state.sources || {}).map(([sourceId, source]) => [sourceId, sourceDraft(source)])
        )
      };
    }

    function main() {
      const request = JSON.parse(fs.readFileSync(0, 'utf8'));
      logRequest(request);

      const state = readState();

      if (request.command === 'bootstrap') {
        process.stdout.write(JSON.stringify(responseFor(request, true, workspaceFor(state), [], [])));
        return;
      }

      if (request.command === 'list') {
        process.stdout.write(JSON.stringify(responseFor(request, true, {
          availableTargets: state.availableTargets || [],
          summaries: buildSummaries(state),
          groupCardEnrichmentBySourceId: buildGroupCardEnrichment(state),
          pinnedSourceIds: state.pinnedSourceIds || [],
          recentProjects: state.recentProjects || [],
          selectedProjectScope: state.selectedProjectScope
            ? { kind: 'project', projectId: state.selectedProjectScope }
            : { kind: 'global' }
        }, [], [])));
        return;
      }

      if (request.command === 'inspect') {
        const sourceId = request.payload && request.payload.sourceId;
        const source = (state.sources || {})[sourceId] || {};
        process.stdout.write(JSON.stringify(responseFor(request, true, {
          summary: buildSummaries(state).find((item) => item.source.id === sourceId),
          source: {
            id: sourceId,
            kind: source.kind || 'git',
            displayName: source.displayName || sourceId,
            originalDisplayName: source.displayName || sourceId,
            locator: source.locator || sourceId
          },
          leafs: (source.leafIds || []).map((leafId) => ({
            id: leafId,
            sourceId,
            title: leafId,
            name: leafId,
            linkName: leafId,
            description: ''
          })),
          binding: {
            selectedLeafIds: source.selectedLeafIds || [],
            targets: Object.fromEntries((source.enabledTargets || []).map((target) => [target, {
              enabled: true,
              leafIds: source.selectedLeafIds || []
            }]))
          }
        }, [], [])));
        return;
      }

      if (request.command === 'inspect-enrichment') {
        const sourceId = request.payload && request.payload.sourceId;
        process.stdout.write(JSON.stringify(responseFor(request, true, {
          sourceMetadata: {
            status: 'ready',
            provider: 'clawhub',
            data: {
              provider: 'clawhub',
              repoUrl: `https://example.com/${sourceId}`,
              starCount: 1200
            }
          }
        }, [], [])));
        return;
      }

      if (request.command === 'toggle-pin') {
        const sourceId = request.payload && request.payload.sourceId;
        const failures = (state.pinFailures && state.pinFailures[sourceId]) || [];
        if (failures.length > 0) {
          process.stdout.write(JSON.stringify(responseFor(request, false, null, [], failures.map((message) => ({
            code: 'pin_failed',
            message
          })))));
          return;
        }

        const pinnedSourceIds = Array.isArray(state.pinnedSourceIds) ? state.pinnedSourceIds.slice() : [];
        if (pinnedSourceIds.includes(sourceId)) {
          state.pinnedSourceIds = pinnedSourceIds.filter((candidate) => candidate !== sourceId);
        } else {
          state.pinnedSourceIds = [...pinnedSourceIds, sourceId];
        }
        writeState(state);

        process.stdout.write(JSON.stringify(responseFor(request, true, {
          pinnedSourceIds: state.pinnedSourceIds
        }, [], [])));
        return;
      }

      if (request.command === 'search-import-groups') {
        const query = String((request.payload && request.payload.query) || '').trim();
        const groups = (state.importGroups || []).filter((group) => !installedCanonicalRepos(state).has(normalizeRepo(group.canonicalRepo)));

        if (!query) {
          process.stdout.write(JSON.stringify(responseFor(request, true, {
            exact: false,
            groups: groups.map((group) => serializeImportGroup(group, false))
          }, [], [])));
          return;
        }

        const normalizedQuery = normalizeRepo(query);
        const exactGroup = groups.find((group) => {
          const candidates = [group.canonicalRepo, group.locator].concat(group.aliases || []).map(normalizeRepo);
          return candidates.includes(normalizedQuery);
        });
        if (exactGroup) {
          process.stdout.write(JSON.stringify(responseFor(request, true, {
            exact: true,
            groups: [serializeImportGroup(exactGroup, false)]
          }, [], [])));
          return;
        }

        const loweredQuery = query.toLowerCase();
        const matched = groups.filter((group) => {
          const values = [
            group.title,
            group.summary,
            group.canonicalRepo,
            group.locator,
            ...(group.aliases || []),
            ...((group.skills || []).map((skill) => skill.title)),
          ].map((value) => String(value || '').toLowerCase());
          return values.some((value) => value.includes(loweredQuery));
        }).map((group) => serializeImportGroup(group, false));

        process.stdout.write(JSON.stringify(responseFor(request, true, {
          exact: false,
          groups: matched
        }, [], [])));
        return;
      }

      if (request.command === 'preview-import-source') {
        const locator = String((request.payload && request.payload.locator) || '');
        const normalizedLocator = normalizeRepo(locator);
        const group = (state.importGroups || []).find((candidate) => {
          const aliases = [candidate.canonicalRepo, candidate.locator].concat(candidate.aliases || []).map(normalizeRepo);
          return aliases.includes(normalizedLocator);
        });

        if (!group) {
          process.stdout.write(JSON.stringify(responseFor(request, true, {
            status: 'failed',
            reasonCode: 'provider_data_unavailable'
          }, [], [])));
          return;
        }

        process.stdout.write(JSON.stringify(responseFor(request, true, {
          status: 'ready',
          version: 2,
          locator: group.locator,
          snapshot: serializeImportGroup(group, false).snapshot,
          skills: (group.skills || []).map((skill) => ({
            providerSkillId: skill.id,
            uiId: skill.id,
            selector: { kind: 'repoPath', path: skill.id },
            title: skill.title,
            summary: skill.summary || '',
            selectorAliases: [skill.id]
          })),
          targets: (group.targets || []).map((target) => ({ id: target })),
          selectedSkills: (group.skills || []).map((skill) => ({
            uiId: skill.id,
            selector: { kind: 'repoPath', path: skill.id }
          })),
          enabledTargets: []
        }, [], [])));
        return;
      }

      if (request.command === 'prepare-import-source') {
        const locator = String((request.payload && request.payload.locator) || '');
        const normalizedLocator = normalizeRepo(locator);
        const group = (state.importGroups || []).find((candidate) => {
          const aliases = [candidate.canonicalRepo, candidate.locator].concat(candidate.aliases || []).map(normalizeRepo);
          return aliases.includes(normalizedLocator);
        });

        if (!group) {
          process.stdout.write(JSON.stringify(responseFor(request, true, {
            status: 'failed',
            reasonCode: 'provider_data_unavailable',
            retryable: true
          }, [], [])));
          return;
        }

        process.stdout.write(JSON.stringify(responseFor(request, true, {
          status: 'ready',
          preparationId: preparationIdFor(group.canonicalRepo),
          locator: group.locator,
          canonicalRepo: group.canonicalRepo,
          preparedAt: '2026-06-04T00:00:00.000Z',
          expiresAt: '2026-06-05T00:00:00.000Z'
        }, [], [])));
        return;
      }

      if (request.command === 'import-source') {
        const locator = String((request.payload && request.payload.locator) || '');
        const normalizedLocator = normalizeRepo(locator);
        const group = (state.importGroups || []).find((candidate) => {
          const aliases = [candidate.canonicalRepo, candidate.locator].concat(candidate.aliases || []).map(normalizeRepo);
          return aliases.includes(normalizedLocator);
        });

        if (!group) {
          process.stdout.write(JSON.stringify(responseFor(request, true, {
            status: 'failed',
            reasonCode: 'provider_data_unavailable'
          }, [], [])));
          return;
        }

        const failureReason = importFailureForGroup(state, group);
        if (failureReason) {
          process.stdout.write(JSON.stringify(responseFor(request, true, {
            status: 'failed',
            reasonCode: failureReason
          }, [], [])));
          return;
        }

        const draft = request.payload && request.payload.draft ? request.payload.draft : {};
        const selectedSkills = Array.isArray(draft.selectedSkills) ? draft.selectedSkills : [];
        const selectedRepoPaths = draft.skillSelectionMode === 'selected'
          ? selectedSkills.map((skill) => skill && skill.selector && skill.selector.path).filter(Boolean)
          : (group.skills || []).map((skill) => skill.id);
        const enabledTargets = Array.isArray(draft.enabledTargets) ? draft.enabledTargets : [];

        if (!state.sources) {
          state.sources = {};
        }
        state.sources[group.id] = {
          displayName: group.title,
          locator: group.locator,
          kind: 'git',
          canonicalRepo: group.canonicalRepo,
          leafIds: (group.skills || []).map((skill) => `${group.id}:${skill.id}`),
          selectedLeafIds: selectedRepoPaths.map((skillId) => `${group.id}:${skillId}`),
          enabledTargets
        };
        writeState(state);

        process.stdout.write(JSON.stringify(responseFor(request, true, {
          status: 'ready',
          sourceId: group.id,
          workspace: workspaceFor(state)
        }, [], [])));
        return;
      }

      if (request.command === 'commit-import-source') {
        const preparationId = String((request.payload && request.payload.preparationId) || '');
        const group = (state.importGroups || []).find((candidate) => preparationIdFor(candidate.canonicalRepo) === preparationId);

        if (!group) {
          process.stdout.write(JSON.stringify(responseFor(request, true, {
            status: 'failed',
            reasonCode: 'provider_data_unavailable'
          }, [], [])));
          return;
        }

        const failureReason = importFailureForGroup(state, group);
        if (failureReason) {
          process.stdout.write(JSON.stringify(responseFor(request, true, {
            status: 'failed',
            reasonCode: failureReason
          }, [], [])));
          return;
        }

        const draft = request.payload && request.payload.draft ? request.payload.draft : {};
        const selectedSkills = Array.isArray(draft.selectedSkills) ? draft.selectedSkills : [];
        const selectedRepoPaths = draft.skillSelectionMode === 'selected'
          ? selectedSkills.map((skill) => skill && skill.selector && skill.selector.path).filter(Boolean)
          : (group.skills || []).map((skill) => skill.id);
        const enabledTargets = Array.isArray(draft.enabledTargets) ? draft.enabledTargets : [];

        if (!state.sources) {
          state.sources = {};
        }
        state.sources[group.id] = {
          displayName: group.title,
          locator: group.locator,
          kind: 'git',
          canonicalRepo: group.canonicalRepo,
          leafIds: (group.skills || []).map((skill) => skill.id),
          selectedLeafIds: selectedRepoPaths,
          enabledTargets
        };
        writeState(state);

        process.stdout.write(JSON.stringify(responseFor(request, true, {
          status: 'ready',
          sourceId: group.id,
          preparationId,
          usedPreparation: true,
          workspace: workspaceFor(state)
        }, [], [])));
        return;
      }

      if (request.command === 'add') {
        const locator = request.payload && request.payload.locator;
        const applyNow = request.payload && request.payload.applyNow === true;
        const sourceId = 'prepared';
        if (!state.sources) {
          state.sources = {};
        }
        if (!state.sources[sourceId]) {
          state.sources[sourceId] = {
            displayName: sourceId,
            locator,
            kind: 'git',
            canonicalRepo: normalizeRepo(locator),
            leafIds: ['prepared-leaf-1', 'prepared-leaf-2'],
            selectedLeafIds: ['prepared-leaf-1', 'prepared-leaf-2'],
            enabledTargets: ['claude-code']
          };
          writeState(state);
        }

        if (applyNow) {
          process.stdout.write(JSON.stringify(responseFor(request, true, {
            manifest: { id: sourceId, locator, kind: 'git' }
          }, [], [])));
          return;
        }

        process.stdout.write(JSON.stringify(responseFor(request, true, {
          sourceId,
          manifest: {
            id: sourceId,
            locator,
            kind: 'git'
          },
          availableTargets: state.availableTargets || [],
          draft: {
            selectedLeafIds: ['prepared-leaf-1', 'prepared-leaf-2'],
            enabledTargets: ['claude-code']
          },
          leafs: [
            {
              id: 'prepared-leaf-1',
              name: 'browse',
              linkName: 'browse',
              relativePath: 'skills/browse',
              description: 'Browse things.'
            },
            {
              id: 'prepared-leaf-2',
              name: 'review',
              linkName: 'review',
              relativePath: 'skills/review',
              description: 'Review things.'
            }
          ]
        }, [], [])));
        return;
      }

      if (request.command === 'apply') {
        const sourceId = request.payload && request.payload.sourceId;
        const draft = request.payload && request.payload.draft ? request.payload.draft : {};
        const failures = (state.applyFailures || {})[sourceId] || [];
        if (failures.length > 0) {
          process.stdout.write(JSON.stringify(responseFor(request, false, null, [], failures.map((message) => ({
            code: 'apply_failed',
            message
          })))));
          return;
        }

        if (!state.sources || !state.sources[sourceId]) {
          process.stdout.write(JSON.stringify(responseFor(request, false, null, [], [{
            code: 'missing_source',
            message: 'Unknown source.'
          }])));
          return;
        }

        state.sources[sourceId].selectedLeafIds = draft.selectedLeafIds || [];
        state.sources[sourceId].enabledTargets = draft.enabledTargets || [];
        writeState(state);
        process.stdout.write(JSON.stringify(responseFor(request, true, {
          actions: [],
          draft: {
            selectedLeafIds: state.sources[sourceId].selectedLeafIds,
            enabledTargets: state.sources[sourceId].enabledTargets
          },
          summary: buildSummaries(state).find((item) => item.source.id === sourceId) || null
        }, [], [])));
        return;
      }

      if (request.command === 'update') {
        const requestedSourceIds = (request.payload && request.payload.sourceIds) || Object.keys(state.sources || {});
        process.stdout.write(JSON.stringify(responseFor(request, true, {
          updated: requestedSourceIds.map((sourceId) => ({ sourceId, changed: false })),
          failed: [],
          ...(state.omitMutationWorkspace ? {} : { workspace: workspaceFor(state) })
        }, [], [])));
        return;
      }

      if (request.command === 'uninstall') {
        const sourceIds = (request.payload && request.payload.sourceIds) || [];
        for (const sourceId of sourceIds) {
          if (state.sources && state.sources[sourceId]) {
            delete state.sources[sourceId];
          }
        }
        state.pinnedSourceIds = (state.pinnedSourceIds || []).filter((sourceId) => !sourceIds.includes(sourceId));
        writeState(state);
        process.stdout.write(JSON.stringify(responseFor(request, true, {
          removed: sourceIds
        }, [], [])));
        return;
      }

      process.stdout.write(JSON.stringify(responseFor(request, true, null, [], [])));
    }

    main();
    """
}
