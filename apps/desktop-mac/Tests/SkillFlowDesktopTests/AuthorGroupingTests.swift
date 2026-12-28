import XCTest
@testable import SkillFlowDesktop

@MainActor
final class AuthorGroupingTests: XCTestCase {
    private func makeCard(
        id: String,
        title: String,
        byline: String? = nil,
        sourceKind: String = "git",
        sourceLocator: String = "https://github.com/acme/repo.git",
        isPinned: Bool = false,
        skillCount: Int = 2,
        resolvedAuthor: String? = nil,
        isVirtualGroup: Bool = false,
        legacyFrozenCollection: Bool = false
    ) -> GroupCardModel {
        let skills = (0..<skillCount).map { idx in
            GroupCardSkill(
                id: "\(id)-skill-\(idx)",
                label: "skill-\(idx)",
                description: "desc",
                isEnabled: true
            )
        }
        return GroupCardModel(
            id: id,
            title: title,
            byline: byline,
            groupPath: nil,
            sourceKind: isVirtualGroup ? "virtual-group" : sourceKind,
            sourceLocator: sourceLocator,
            isPinned: isPinned,
            health: "ACTIVE",
            warningCount: 0,
            errorCount: 0,
            skillSelection: .full,
            targetSelection: .full,
            stats: GroupCardStats(downloadCount: nil, starCount: nil, githubURL: nil, localPath: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: skills,
            targets: [],
            saveState: SaveState(phase: .idle, detail: nil),
            resolvedAuthor: resolvedAuthor,
            virtualGroupMeta: isVirtualGroup ? VirtualGroupMeta(memberSourceCount: 2, sources: [], missingLeafRefs: []) : nil,
            legacyFrozenCollection: legacyFrozenCollection
        )
    }

    func testViewPreferencesPersistsAuthorGroupingAndDecodesLegacyJSON() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("skillflow-author-grouping-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let legacyJSON = """
        {
          "schemaVersion": 2,
          "migrationGeneration": "mg_test",
          "agentDisplayVisibility": {},
          "groupTags": { "schemaVersion": 3, "tagsByGroupKey": {}, "orderedTagKeys": [], "orderingMode": "defaultCount" },
          "viewPreferences": {
            "homeLayout": "cards",
            "collapsedMatrixGroupIds": [],
            "isHomeBulkSelectionMode": false
          }
        }
        """
        try legacyJSON.data(using: .utf8)?.write(to: root.appendingPathComponent("desktop.json"))

        let suite = UserDefaults(suiteName: "skillflow-test-\(UUID().uuidString)")!
        let store = DesktopWorkspaceMemoryStore(
            stateRootURL: root,
            suiteUserDefaults: suite,
            legacyDomainNames: []
        )
        let loadedLegacy = store.loadViewPreferences()
        XCTAssertEqual(loadedLegacy.homeGroupingMode, .source)
        XCTAssertEqual(loadedLegacy.collapsedAuthorKeys, [])

        store.saveViewPreferences(
            DesktopViewPreferences(
                homeLayout: .cards,
                lastAgentViewId: nil,
                collapsedMatrixGroupIds: [],
                isHomeBulkSelectionMode: false,
                homeGroupingMode: .author,
                collapsedAuthorKeys: ["@anthropics", "@vercel-labs"]
            )
        )
        let reloaded = store.loadViewPreferences()
        XCTAssertEqual(reloaded.homeGroupingMode, .author)
        XCTAssertEqual(reloaded.collapsedAuthorKeys, ["@anthropics", "@vercel-labs"])
    }

    func testResolveAuthorFollowsPriorityOwnerThenFrontmatterThenFallbackNil() {
        XCTAssertEqual(
            AuthorGroupingResolver.resolveAuthor(
                sourceKind: "git",
                sourceLocator: "https://github.com/vercel-labs/agent-skills.git",
                snapshotOwnerSlug: "anthropics",
                metadataOwnerHandle: "@someone",
                leafAuthors: ["frontmatter-author"]
            ),
            "@anthropics"
        )

        XCTAssertEqual(
            AuthorGroupingResolver.resolveAuthor(
                sourceKind: "git",
                sourceLocator: "https://github.com/vercel-labs/agent-skills.git",
                snapshotOwnerSlug: nil,
                metadataOwnerHandle: nil,
                leafAuthors: ["frontmatter-author"]
            ),
            "@vercel-labs"
        )

        XCTAssertEqual(
            AuthorGroupingResolver.resolveAuthor(
                sourceKind: "git",
                sourceLocator: "vintlin/vint-draw",
                snapshotOwnerSlug: nil,
                metadataOwnerHandle: nil,
                leafAuthors: []
            ),
            "@vintlin"
        )

        XCTAssertEqual(
            AuthorGroupingResolver.resolveAuthor(
                sourceKind: "git",
                sourceLocator: "github:obra/superpowers",
                snapshotOwnerSlug: nil,
                metadataOwnerHandle: nil,
                leafAuthors: []
            ),
            "@obra"
        )

        XCTAssertNil(
            AuthorGroupingResolver.resolveAuthor(
                sourceKind: "local",
                sourceLocator: "/Users/Vint/Home/001_Projects/007_Skills/006_vint-drop",
                snapshotOwnerSlug: nil,
                metadataOwnerHandle: nil,
                leafAuthors: []
            )
        )

        XCTAssertEqual(
            AuthorGroupingResolver.resolveAuthor(
                sourceKind: "local",
                sourceLocator: "/Users/test/my-skills",
                snapshotOwnerSlug: nil,
                metadataOwnerHandle: nil,
                leafAuthors: ["Alice", "Alice"]
            ),
            "@Alice"
        )

        XCTAssertNil(
            AuthorGroupingResolver.resolveAuthor(
                sourceKind: "local",
                sourceLocator: "/Users/test/my-skills",
                snapshotOwnerSlug: nil,
                metadataOwnerHandle: nil,
                leafAuthors: []
            )
        )

        XCTAssertNil(
            AuthorGroupingResolver.resolveAuthor(
                sourceKind: "virtual-group",
                sourceLocator: "virtual://group-1",
                snapshotOwnerSlug: "anthropics",
                metadataOwnerHandle: "@anthropics",
                leafAuthors: ["Alice"]
            )
        )
    }

    func testAuthorGroupedSectionsIsolatePinnedVirtualGroupsAndUnattributedSources() {
        let cards = [
            makeCard(id: "pin-1", title: "Pinned Repo", isPinned: true, skillCount: 3, resolvedAuthor: "@anthropics"),
            makeCard(id: "vg-1", title: "My Virtual Group", skillCount: 4, isVirtualGroup: true),
            makeCard(id: "anth-1", title: "skills", skillCount: 5, resolvedAuthor: "@anthropics"),
            makeCard(id: "anth-2", title: "claude-code", skillCount: 2, resolvedAuthor: "@Anthropics"),
            makeCard(id: "local-1", title: "local-notes", sourceKind: "local", sourceLocator: "/tmp/local", skillCount: 1, resolvedAuthor: nil),
        ]

        let sections = HomeScreenContainer.authorGroupedSections(
            from: cards,
            collapsedAuthorKeys: ["@anthropics"]
        )

        XCTAssertEqual(sections.map(\.kind), [.pinned, .author("@anthropics"), .standalone])
        XCTAssertEqual(sections[0].cards.map(\.id), ["pin-1"])

        let authorSection = sections[1]
        XCTAssertEqual(authorSection.authorHandle, "@anthropics")
        XCTAssertEqual(authorSection.cards.map(\.id), ["anth-1", "anth-2"])
        XCTAssertEqual(authorSection.repositoryCount, 2)
        XCTAssertEqual(authorSection.skillCount, 7)
        XCTAssertTrue(authorSection.isCollapsed)

        XCTAssertEqual(sections[2].cards.map(\.id), ["vg-1", "local-1"])
    }

    func testAuthorGroupedCardsMergeReposByAuthorAndFallbackWhenAuthorMissing() {
        let anthRepo1 = GroupCardModel(
            id: "anth-1",
            title: "skills",
            byline: "by @anthropics",
            groupPath: nil,
            sourceKind: "git",
            sourceLocator: "https://github.com/anthropics/skills",
            isPinned: false,
            health: "HEALTHY",
            warningCount: 0,
            errorCount: 0,
            skillSelection: .full,
            targetSelection: .full,
            stats: GroupCardStats(downloadCount: 10, starCount: 5, githubURL: "https://github.com/anthropics/skills", localPath: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [
                GroupCardSkill(id: "anth-1:s1", label: "Skill 1", description: "", isEnabled: true, sourceId: "anth-1"),
                GroupCardSkill(id: "anth-1:s2", label: "Skill 2", description: "", isEnabled: true, sourceId: "anth-1"),
            ],
            targets: [
                GroupCardTarget(id: "claude-code", label: "Claude Code", shortLabel: "CC", isEnabled: true, selectionState: .all),
                GroupCardTarget(id: "codex", label: "Codex", shortLabel: "CX", isEnabled: true, selectionState: .all),
            ],
            saveState: SaveState(phase: .idle, detail: nil),
            resolvedAuthor: "@anthropics"
        )
        let anthRepo2 = GroupCardModel(
            id: "anth-2",
            title: "claude-code",
            byline: "by @Anthropics",
            groupPath: nil,
            sourceKind: "git",
            sourceLocator: "https://github.com/Anthropics/claude-code",
            isPinned: true,
            health: "WARNING",
            warningCount: 1,
            errorCount: 0,
            skillSelection: .empty,
            targetSelection: .partial,
            stats: GroupCardStats(downloadCount: 20, starCount: 7, githubURL: "https://github.com/Anthropics/claude-code", localPath: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [
                GroupCardSkill(id: "anth-2:s3", label: "Skill 3", description: "", isEnabled: false, sourceId: "anth-2"),
            ],
            targets: [
                GroupCardTarget(id: "claude-code", label: "Claude Code", shortLabel: "CC", isEnabled: true, selectionState: .all),
                GroupCardTarget(id: "codex", label: "Codex", shortLabel: "CX", isEnabled: false, selectionState: TargetSelectionTriState.none),
            ],
            saveState: SaveState(phase: .idle, detail: nil),
            resolvedAuthor: "@Anthropics"
        )
        let virtualGroup = makeCard(id: "vg-1", title: "My Virtual Group", skillCount: 2, isVirtualGroup: true)
        let noAuthorLocal = makeCard(
            id: "local-1",
            title: "local-notes",
            sourceKind: "local",
            sourceLocator: "/tmp/local",
            skillCount: 1,
            resolvedAuthor: nil
        )

        let grouped = HomeScreenContainer.authorGroupedCards(
            from: [virtualGroup, anthRepo1, noAuthorLocal, anthRepo2],
            locale: Locale(identifier: "en")
        )

        XCTAssertEqual(grouped.count, 3)
        // Pinned author card sorts first.
        let authorCard = grouped[0]
        XCTAssertTrue(authorCard.isAuthorGroup)
        XCTAssertEqual(authorCard.id, "author-group:@anthropics")
        XCTAssertEqual(authorCard.title, "@anthropics")
        XCTAssertTrue(authorCard.isPinned)
        XCTAssertEqual(authorCard.memberSourceIds, ["anth-1", "anth-2"])
        XCTAssertEqual(authorCard.skills.map(\.id), ["anth-1:s1", "anth-1:s2", "anth-2:s3"])
        XCTAssertEqual(authorCard.skills.map(\.sourceId), ["anth-1", "anth-1", "anth-2"])
        XCTAssertEqual(authorCard.skills.map(\.sourceTitle), ["skills", "skills", "claude-code"])
        XCTAssertEqual(authorCard.skillSelection, .partial)
        XCTAssertEqual(authorCard.targets.first(where: { $0.id == "claude-code" })?.selectionState, .all)
        XCTAssertEqual(authorCard.targets.first(where: { $0.id == "codex" })?.selectionState, .partial)
        XCTAssertEqual(authorCard.targetSelection, .partial)
        XCTAssertEqual(authorCard.stats.downloadCount, 30)
        XCTAssertEqual(authorCard.stats.starCount, 12)
        XCTAssertEqual(authorCard.stats.githubURL, "https://github.com/anthropics")
        XCTAssertEqual(authorCard.health, "WARNING")
        XCTAssertEqual(authorCard.warningCount, 1)

        // Virtual group and no-author local repo remain standalone cards.
        XCTAssertEqual(grouped[1].id, "vg-1")
        XCTAssertFalse(grouped[1].isAuthorGroup)
        XCTAssertEqual(grouped[2].id, "local-1")
        XCTAssertFalse(grouped[2].isAuthorGroup)
    }

    func testHomeViewModelLayoutAndMatrixCollapsePreserveAuthorGroupingPreferences() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("skillflow-home-vm-prefs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let suite = UserDefaults(suiteName: "skillflow-test-\(UUID().uuidString)")!
        let store = DesktopWorkspaceMemoryStore(
            stateRootURL: root,
            suiteUserDefaults: suite,
            legacyDomainNames: []
        )
        store.ensureMigratedFromLegacyDomains()
        store.updateViewPreferences { preferences in
            preferences.homeGroupingMode = .author
            preferences.collapsedAuthorKeys = ["@anthropics", "@vercel-labs"]
        }

        let state = DesktopAppState()
        let viewModel = HomeViewModel(state: state, workspaceMemoryStore: store)
        XCTAssertEqual(state.view.homeGroupingMode, .author)
        XCTAssertEqual(state.view.collapsedAuthorKeys, ["@anthropics", "@vercel-labs"])

        viewModel.homeLayout = .listMatrix
        viewModel.collapsedMatrixGroupIds = ["group-a", "group-b"]
        await viewModel.flushPendingViewPreferencesPersistence()

        let reloaded = store.loadViewPreferences()
        XCTAssertEqual(reloaded.homeLayout, .listMatrix)
        XCTAssertEqual(reloaded.collapsedMatrixGroupIds, ["group-a", "group-b"])
        XCTAssertEqual(reloaded.homeGroupingMode, .author)
        XCTAssertEqual(reloaded.collapsedAuthorKeys, ["@anthropics", "@vercel-labs"])
    }

    func testHomeScreenContainerReloadViewPreferencesRefreshesExternalUpdates() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("skillflow-home-reload-prefs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let suite = UserDefaults(suiteName: "skillflow-test-\(UUID().uuidString)")!
        let store = DesktopWorkspaceMemoryStore(
            stateRootURL: root,
            suiteUserDefaults: suite,
            legacyDomainNames: []
        )
        store.ensureMigratedFromLegacyDomains()

        let state = DesktopAppState()
        let mainViewModel = MainViewModel(bridgeClient: BridgeClient())
        let tagController = GroupTagController(
            state: state,
            store: DesktopGroupTagStore(userDefaults: suite),
            recommendationsProvider: { [] },
            sourceCanonicalRepo: { _ in nil },
            sourceLocator: { _ in nil }
        )
        let settingsViewModel = SettingsViewModel(state: state)
        let importContainer = ImportScreenContainer(state: state, mainViewModel: mainViewModel)
        let detailContainer = DetailScreenContainer(state: state, detailSnapshot: { _ in nil })
        let homeContainer = HomeScreenContainer(
            state: state,
            mainViewModel: mainViewModel,
            groupTagController: tagController,
            settingsViewModel: settingsViewModel,
            importContainer: importContainer,
            detailContainer: detailContainer,
            workspaceMemoryStore: store
        )

        XCTAssertEqual(homeContainer.homeGroupingMode, .source)
        XCTAssertEqual(homeContainer.collapsedAuthorKeys, [])

        // Simulate external / iCloud sync update to desktop.json
        store.updateViewPreferences { preferences in
            preferences.homeLayout = .listMatrix
            preferences.homeGroupingMode = .author
            preferences.collapsedAuthorKeys = ["@OpenAI", "@anthropics"]
        }

        homeContainer.reloadViewPreferences()
        XCTAssertEqual(state.view.homeLayout, .listMatrix)
        XCTAssertEqual(homeContainer.homeGroupingMode, .author)
        XCTAssertEqual(homeContainer.collapsedAuthorKeys, ["@anthropics", "@openai"])
    }

    func testBatchAuthorTagsPropagateAddAndRemoveAcrossMemberRepos() {
        let suite = UserDefaults(suiteName: "skillflow-author-tags-\(UUID().uuidString)")!
        let state = DesktopAppState()
        let controller = GroupTagController(
            state: state,
            store: DesktopGroupTagStore(userDefaults: suite),
            recommendationsProvider: { [] },
            sourceCanonicalRepo: { _ in nil },
            sourceLocator: { _ in nil },
            randomAccent: { .blue }
        )
        let locale = Locale(identifier: "zh-Hans")
        let memberIds = ["vintlin-vint-draw", "vintlin-vint-slides", "vintlin-vint-drop"]

        // Pre-fill one repo to max tag limit (3) to verify partial-add skips full repos gracefully.
        XCTAssertEqual(controller.addCustomTag("效率", accent: .green, toSourceId: memberIds[2], locale: locale), .added)
        XCTAssertEqual(controller.addCustomTag("工具", accent: .orange, toSourceId: memberIds[2], locale: locale), .added)
        XCTAssertEqual(controller.addCustomTag("系统", accent: .purple, toSourceId: memberIds[2], locale: locale), .added)

        XCTAssertTrue(controller.canAddTag(forSourceIds: memberIds, locale: locale))
        XCTAssertEqual(
            controller.addCustomTag("设计", accent: .pink, toSourceIds: memberIds, locale: locale),
            .added
        )

        // First two repos receive "设计" with identical accent; third full repo stays untouched at 3 tags.
        XCTAssertEqual(controller.resolvedTags(forSourceId: memberIds[0], locale: locale).map(\.title), ["设计"])
        XCTAssertEqual(controller.resolvedTags(forSourceId: memberIds[1], locale: locale).map(\.title), ["设计"])
        XCTAssertEqual(controller.resolvedTags(forSourceId: memberIds[2], locale: locale).map(\.title), ["效率", "工具", "系统"])

        // Union tags include all deduplicated member tags.
        let unionTags = controller.resolvedTags(forSourceIds: memberIds, locale: locale)
        XCTAssertEqual(unionTags.map(\.title), ["设计", "效率", "工具", "系统"])

        // Removing "设计" removes it from every member repo that has it.
        let designId = try! XCTUnwrap(unionTags.first(where: { $0.title == "设计" })?.id)
        XCTAssertEqual(controller.removeCustomTag(designId, fromSourceIds: memberIds, locale: locale), .removed)
        XCTAssertTrue(controller.resolvedTags(forSourceId: memberIds[0], locale: locale).isEmpty)
        XCTAssertTrue(controller.resolvedTags(forSourceId: memberIds[1], locale: locale).isEmpty)
    }
}
