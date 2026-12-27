import Foundation
import XCTest

@testable import SkillFlowDesktop

@MainActor
final class Wave3BDesktopUITests: XCTestCase {
    private let suiteName = "Wave3BDesktopUITests"

    override func setUp() {
        super.setUp()
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    // MARK: - Detail Mini-Filter Logic & Batch Toggle

    func testDetailSkillListFilterSearchesByTitleNameAndDescriptionAndCountsAllEnabledDisabled() {
        let skills: [DetailSkill] = [
            makeDetailSkill(id: "alpha/tdd", title: "TDD Workflow", summary: "Red-green-refactor loop", isEnabled: true),
            makeDetailSkill(id: "alpha/review", title: "Code Review", summary: "Standards and spec audit", isEnabled: false),
            makeDetailSkill(id: "alpha/docs", title: "Perfect Docs", summary: "Documentation architecture", isEnabled: true),
            makeDetailSkill(id: "alpha/grill", title: "Grill Me", summary: "Stress-test technical specs", isEnabled: false),
        ]

        var filter = DetailSkillListFilter()
        let counts = filter.counts(for: skills)
        XCTAssertEqual(counts, .init(all: 4, enabled: 2, disabled: 2))
        XCTAssertEqual(filter.filteredSkills(from: skills).map(\.id), ["alpha/tdd", "alpha/review", "alpha/docs", "alpha/grill"])

        filter.mode = .enabled
        XCTAssertEqual(filter.filteredSkills(from: skills).map(\.id), ["alpha/tdd", "alpha/docs"])

        filter.mode = .disabled
        XCTAssertEqual(filter.filteredSkills(from: skills).map(\.id), ["alpha/review", "alpha/grill"])

        // Search matches description ("spec") across disabled skills.
        filter.query = "spec"
        XCTAssertEqual(filter.filteredSkills(from: skills).map(\.id), ["alpha/review", "alpha/grill"])

        // Search matches id ("tdd") in all mode.
        filter.mode = .all
        filter.query = "TDD"
        XCTAssertEqual(filter.filteredSkills(from: skills).map(\.id), ["alpha/tdd"])

        // Whitespace-only query acts as empty.
        filter.query = "   "
        XCTAssertEqual(filter.filteredSkills(from: skills).count, 4)
    }

    func testDetailScreenContainerBatchSetSkillsEnabledDelegatesFilteredIds() async {
        let state = DesktopAppState()
        var recordedBatchCalls: [([String], Bool, String)] = []
        let container = DetailScreenContainer(
            state: state,
            detailSnapshot: { _ in nil },
            setSkillsEnabled: { skillIds, enabled, sourceId in
                recordedBatchCalls.append((skillIds, enabled, sourceId))
            }
        )

        await container.setSkillsEnabled(["s1", "s2"], enabled: true, sourceId: "pack")
        await container.setSkillsEnabled(["s1"], enabled: false, sourceId: "pack")

        XCTAssertEqual(recordedBatchCalls.count, 2)
        XCTAssertEqual(recordedBatchCalls[0].0, ["s1", "s2"])
        XCTAssertTrue(recordedBatchCalls[0].1)
        XCTAssertEqual(recordedBatchCalls[0].2, "pack")
        XCTAssertEqual(recordedBatchCalls[1].0, ["s1"])
        XCTAssertFalse(recordedBatchCalls[1].1)
    }

    func testLiveLocalSourceMarksDocumentsReadOnlyInDetailContentCatalog() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Wave3BLiveCatalog-\(UUID().uuidString)", isDirectory: true)
        let skillDir = root.appendingPathComponent("my-skill", isDirectory: true)
        try FileManager.default.createDirectory(at: skillDir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }

        let skillFile = skillDir.appendingPathComponent("SKILL.md")
        try "# Live Skill\n".write(to: skillFile, atomically: true, encoding: .utf8)

        let context = DetailContentCatalog.Context(
            sourceId: "live-src",
            groupPath: root.path,
            fileTreeTitle: "File Tree",
            skills: [
                .init(
                    id: "live-src:my-skill",
                    linkName: "my-skill",
                    name: "My Skill",
                    title: "My Skill",
                    description: "A live skill",
                    skillFilePath: skillFile.path,
                    absolutePath: skillDir.path,
                    relativePath: "my-skill",
                    projectedName: nil
                ),
            ],
            gitHubRepo: nil,
            editableSkillDocuments: false,
            isLiveLocalSource: true
        )

        let snapshot = DetailContentCatalog().snapshot(for: context)
        let skillContent = try XCTUnwrap(snapshot.skillsByLeafId["live-src:my-skill"])
        let skillDoc = try XCTUnwrap(skillContent.documents.first)
        XCTAssertFalse(skillDoc.isEditable)
    }

    // MARK: - Local Mode Recommendation

    func testLocalImportModeRecommendsCopyForTemporaryDownloadAndExternalVolumePaths() {
        let home = "/Users/tester"
        XCTAssertEqual(LocalImportMode.recommended(for: "~/Downloads/my-skills", homeDirectory: home), .copy)
        XCTAssertEqual(LocalImportMode.recommended(for: "/Users/tester/Downloads", homeDirectory: home), .copy)
        XCTAssertEqual(LocalImportMode.recommended(for: "/Users/tester/Downloads/pack/skills", homeDirectory: home), .copy)
        XCTAssertEqual(LocalImportMode.recommended(for: "/tmp/extracted-skills", homeDirectory: home), .copy)
        XCTAssertEqual(LocalImportMode.recommended(for: "/private/tmp/skills", homeDirectory: home), .copy)
        XCTAssertEqual(LocalImportMode.recommended(for: "/var/folders/ab/cd/T/skills", homeDirectory: home), .copy)
        XCTAssertEqual(LocalImportMode.recommended(for: "/Volumes/USBDrive/skills", homeDirectory: home), .copy)
        XCTAssertEqual(LocalImportMode.recommended(for: "file:///tmp/skills", homeDirectory: home), .copy)
    }

    func testLocalImportModeRecommendsLiveForPersistentWorkspacePaths() {
        let home = "/Users/tester"
        XCTAssertEqual(LocalImportMode.recommended(for: "~/Projects/my-skills", homeDirectory: home), .live)
        XCTAssertEqual(LocalImportMode.recommended(for: "/Users/tester/Home/005_Skills", homeDirectory: home), .live)
        XCTAssertEqual(LocalImportMode.recommended(for: "/Users/tester/Documents/agent-skills", homeDirectory: home), .live)
        XCTAssertEqual(LocalImportMode.recommended(for: "/Users/tester/DownloadsBackup/skills", homeDirectory: home), .live)
    }

    // MARK: - Settings iCloud Sync Toggle & Status Formatting

    func testSettingsICloudSyncTogglePersistsThroughCommandFacadeAndRunsSync() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        let transport = Wave3BSyncCommandStub()
        let syncSpy = Wave3BInlineSyncSpy()
        let coordinator = ICloudSyncCoordinator(
            adapter: syncSpy,
            gateway: syncSpy,
            isEnabled: false,
            debounceInterval: .milliseconds(5),
            retryDelays: []
        )
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            commandFacade: transport,
            syncCoordinator: coordinator
        )

        XCTAssertFalse(viewModel.iCloudSyncEnabled)
        XCTAssertEqual(viewModel.iCloudSyncStatus, .disabled)
        XCTAssertFalse(viewModel.canSyncICloudNow)

        await viewModel.setICloudSyncEnabled(true)

        XCTAssertEqual(transport.setEnabledCalls, [true])
        XCTAssertTrue(viewModel.iCloudSyncEnabled)
        XCTAssertEqual(syncSpy.writes.count, 1)
        XCTAssertNotNil(viewModel.iCloudSyncLastSyncedAt)
        if case .synced = viewModel.iCloudSyncStatus {
            // expected
        } else {
            XCTFail("Expected synced status, got \(viewModel.iCloudSyncStatus)")
        }

        await viewModel.setICloudSyncEnabled(false)
        XCTAssertEqual(transport.setEnabledCalls, [true, false])
        XCTAssertFalse(viewModel.iCloudSyncEnabled)
        XCTAssertEqual(viewModel.iCloudSyncStatus, .disabled)
    }

    func testSettingsICloudSyncStatusFormattingCoversAllStatesInSupportedLocales() {
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let justNow = now.addingTimeInterval(-10)
        let en = Locale(identifier: "en")
        let zh = Locale(identifier: "zh-Hans")
        let ja = Locale(identifier: "ja")

        XCTAssertEqual(SettingsViewModel.formatICloudSyncStatus(.disabled, lastSyncedAt: nil, locale: en, now: now), "Off")
        XCTAssertEqual(SettingsViewModel.formatICloudSyncStatus(.disabled, lastSyncedAt: nil, locale: zh, now: now), "已关闭")
        XCTAssertEqual(SettingsViewModel.formatICloudSyncStatus(.disabled, lastSyncedAt: nil, locale: ja, now: now), "オフ")

        XCTAssertEqual(SettingsViewModel.formatICloudSyncStatus(.syncing, lastSyncedAt: nil, locale: en, now: now), "Syncing…")
        XCTAssertEqual(SettingsViewModel.formatICloudSyncStatus(.syncing, lastSyncedAt: nil, locale: zh, now: now), "正在同步…")

        XCTAssertEqual(
            SettingsViewModel.formatICloudSyncStatus(.synced(at: justNow), lastSyncedAt: justNow, locale: en, now: now),
            "Synced · just now"
        )
        XCTAssertEqual(
            SettingsViewModel.formatICloudSyncStatus(.synced(at: justNow), lastSyncedAt: justNow, locale: zh, now: now),
            "已同步 · 刚刚"
        )

        XCTAssertEqual(
            SettingsViewModel.formatICloudSyncStatus(.unavailable(reason: .iCloudDriveDisabled), lastSyncedAt: nil, locale: en, now: now),
            "iCloud Drive unavailable"
        )
        XCTAssertEqual(
            SettingsViewModel.formatICloudSyncStatus(.unavailable(reason: .permissionDenied), lastSyncedAt: nil, locale: zh, now: now),
            "没有 iCloud 云盘读写权限"
        )
        XCTAssertEqual(
            SettingsViewModel.formatICloudSyncStatus(.failed(message: "Custom failure"), lastSyncedAt: nil, locale: en, now: now),
            "Custom failure"
        )
    }

    // MARK: - Home Top Bar, Relocate Local Source & Legacy Collection Unpack

    func testHomeTopBarFixedControlsWidthReflectsFourButtonsAfterRetiringGroupEditor() {
        let withoutIndicator = MainView.fixedHomeMainHeaderControlsWidth(
            reservedHorizontalPadding: MainView.homeMainHeaderHorizontalPadding,
            includesSidebarToggle: false,
            includesUpdateIndicator: false
        )
        let expectedWithoutIndicator = (MainView.toolbarButtonSize * 4)
            + MainView.homeMainHeaderBrandWidth
            + MainView.homeMainHeaderHorizontalPadding
            + (MainView.homeMainHeaderItemSpacing * 6)
        XCTAssertEqual(withoutIndicator, expectedWithoutIndicator)

        let withIndicator = MainView.fixedHomeMainHeaderControlsWidth(
            reservedHorizontalPadding: MainView.homeMainHeaderHorizontalPadding,
            includesSidebarToggle: false,
            includesUpdateIndicator: true
        )
        XCTAssertEqual(
            withIndicator - withoutIndicator,
            MainView.toolbarButtonSize + MainView.homeMainHeaderItemSpacing
        )
    }

    func testRelocateLocalSourcePlumbsCommandAndNotifiesSync() async {
        let command = Wave3BSyncCommandStub()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            commandFacade: command
        )

        let ok = await model.relocateLocalSource(sourceId: "live-alpha", newPath: "/Users/tester/Projects/live-alpha")

        XCTAssertTrue(ok)
        XCTAssertEqual(command.relocateCalls.count, 1)
        XCTAssertEqual(command.relocateCalls.first?.sourceId, "live-alpha")
        XCTAssertEqual(command.relocateCalls.first?.newPath, "/Users/tester/Projects/live-alpha")
    }

    func testRestoreCollectionSourcesSurfacesMissingOriginsBeforeForceConfirm() async {
        let command = Wave3BSyncCommandStub()
        command.restoreResponses = [
            BridgeResponse(
                protocolVersion: "1.0",
                requestId: "r1",
                command: .restoreCollectionSources,
                ok: false,
                data: nil,
                warnings: [],
                errors: [
                    BridgeIssue(
                        code: "COLLECTION_ORIGIN_MISSING",
                        message: "Missing origin source(s): alpha"
                    ),
                ]
            ),
            BridgeResponse(
                protocolVersion: "1.0",
                requestId: "r2",
                command: .restoreCollectionSources,
                ok: true,
                data: AnyCodable(["restoredSourceIds": []]),
                warnings: [],
                errors: []
            ),
        ]

        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: Wave3BEmptyQueryStub(),
            commandFacade: command
        )

        let firstOutcome = await model.restoreCollectionSources(collectionId: "col-1", force: false)
        XCTAssertEqual(firstOutcome, .missingOrigins(message: "Missing origin source(s): alpha"))
        XCTAssertEqual(command.restoreCalls.map(\.force), [false])

        let secondOutcome = await model.restoreCollectionSources(collectionId: "col-1", force: true)
        XCTAssertEqual(secondOutcome, .restored)
        XCTAssertEqual(command.restoreCalls.map(\.force), [false, true])
    }

    func testImportScreenContainerChooseLocalFolderAutoSelectsModeAndPlumbsLocalMode() async {
        let state = DesktopAppState()
        state.view.currentRoute = .importPage
        let query = Wave3BLocalFolderQueryStub()
        let command = Wave3BSyncCommandStub()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )
        let container = ImportScreenContainer(state: state, mainViewModel: model)

        await container.chooseLocalFolder("/tmp/downloaded-pack")

        XCTAssertEqual(container.importPageMode, .localScan)
        XCTAssertEqual(container.localSubMode, .importFolder)
        XCTAssertEqual(container.folderLocalMode, .copy)
        XCTAssertEqual(query.previewLocalModes, ["copy"])

        let previewCard = container.localFolderPreviewCard(locale: Locale(identifier: "en"))
        XCTAssertEqual(previewCard?.duplicateLeafs.count, 1)
        XCTAssertEqual(previewCard?.localMode, "copy")

        container.setFolderLocalMode(.live)
        XCTAssertEqual(container.folderLocalMode, .live)
        if let updatedCard = container.localFolderPreviewCard(locale: Locale(identifier: "en")) {
            await container.importGroup(updatedCard)
            XCTAssertEqual(command.importedLocalModes, ["live"])
        } else {
            XCTFail("Expected local folder preview card")
        }
    }

    func testImportScreenContainerSubmitSearchRoutesExistingLocalDirectoryToLocalFolderFlow() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("skillflow-submit-search-local-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        XCTAssertEqual(
            ImportScreenContainer.resolvedExistingLocalDirectoryPath(from: "  \"\(tempDir.path)\"  "),
            tempDir.path
        )
        XCTAssertNil(ImportScreenContainer.resolvedExistingLocalDirectoryPath(from: "https://github.com/acme/skills"))
        XCTAssertNil(ImportScreenContainer.resolvedExistingLocalDirectoryPath(from: "/nonexistent/skillflow/path-\(UUID().uuidString)"))

        let state = DesktopAppState()
        state.view.currentRoute = .importPage
        let query = Wave3BLocalFolderQueryStub()
        let command = Wave3BSyncCommandStub()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )
        let container = ImportScreenContainer(state: state, mainViewModel: model)
        container.screenState.searchText = tempDir.path

        await container.submitSearch(tempDir.path)

        XCTAssertEqual(container.importPageMode, .localScan)
        XCTAssertEqual(container.localSubMode, .importFolder)
        XCTAssertEqual(container.screenState.searchText, "")
        XCTAssertEqual(container.screenState.selectedFolderPath, tempDir.path)
        XCTAssertEqual(query.previewLocalModes.count, 1)
    }

    func testApplyCachedGroupCardEnrichmentUpdatesGroupPathAfterExternalRelocate() {
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: Wave3BEmptyQueryStub(),
            commandFacade: Wave3BSyncCommandStub()
        )
        let summary = SourceManagement.WorkflowSummary(
            sourceId: "live-relocate",
            sourceKind: "local",
            sourceDisplayName: "005_Skills",
            sourceOriginalDisplayName: "005_Skills",
            sourceLocator: "/tmp/old-path/005_Skills",
            sourceCanonicalRepo: nil,
            selectionMode: .all,
            leafs: [],
            selectedLeafIds: [],
            enabledTargets: [],
            targetLeafIdsByTarget: [:],
            health: "ACTIVE",
            warningCount: 0,
            errorCount: 0,
            updatedAt: "2026-01-01T00:00:00Z",
            sourceMetadata: SourceSummaryPayload(localMode: "live", availability: "available", duplicateLeafs: nil)
        )
        let row = SourceRow(
            id: "live-relocate",
            displayName: "005_Skills",
            locator: "/tmp/old-path/005_Skills",
            kind: "local",
            status: "ACTIVE",
            lastUpdate: "2026-01-01T00:00:00Z",
            warningCount: 0,
            errorCount: 0
        )

        model.applyCachedGroupCardEnrichment([
            "groupCardEnrichmentBySourceId": [
                "live-relocate": [
                    "groupPath": "/tmp/old-path/005_Skills",
                ],
            ],
        ])
        XCTAssertEqual(
            model.groupCardMetadata(sourceId: "live-relocate", summary: summary, row: row).stats.localPath,
            "/tmp/old-path/005_Skills"
        )

        model.applyCachedGroupCardEnrichment([
            "groupCardEnrichmentBySourceId": [
                "live-relocate": [
                    "groupPath": "/tmp/new-path/005_Skills_moved",
                ],
            ],
        ])
        XCTAssertEqual(
            model.groupCardMetadata(sourceId: "live-relocate", summary: summary, row: row).stats.localPath,
            "/tmp/new-path/005_Skills_moved"
        )
    }

    // MARK: - Helpers

    private func makeDetailSkill(
        id: String,
        title: String,
        summary: String,
        isEnabled: Bool
    ) -> DetailSkill {
        DetailSkill(
            id: id,
            title: title,
            summary: summary,
            version: nil,
            author: "@local",
            originLabel: "local",
            starCount: nil,
            folderPath: nil,
            relativeFolderPath: nil,
            documents: [],
            detailLines: [],
            documentContent: "",
            isEnabled: isEnabled,
            warningCount: 0
        )
    }
}

@MainActor
private final class Wave3BSyncCommandStub: DesktopCommandTransporting {
    struct RelocateCall: Equatable {
        let sourceId: String
        let newPath: String
    }

    struct RestoreCall: Equatable {
        let collectionId: String
        let force: Bool
    }

    var setEnabledCalls: [Bool] = []
    var relocateCalls: [RelocateCall] = []
    var restoreCalls: [RestoreCall] = []
    var restoreResponses: [BridgeResponse] = []
    var importedLocalModes: [String?] = []

    func portableSyncStatus() async throws -> BridgeResponse {
        BridgeResponse(
            protocolVersion: "1.0",
            requestId: "status",
            command: .portableSyncStatus,
            ok: true,
            data: AnyCodable([
                "enabled": false,
                "deviceId": "dev-1",
                "lastSyncedRevision": 0,
            ]),
            warnings: [],
            errors: []
        )
    }

    func setPortableSyncEnabled(_ enabled: Bool) async throws -> BridgeResponse {
        setEnabledCalls.append(enabled)
        return BridgeResponse(
            protocolVersion: "1.0",
            requestId: "set-enabled",
            command: .setPortableSyncEnabled,
            ok: true,
            data: AnyCodable([
                "enabled": enabled,
                "deviceId": "dev-1",
                "lastSyncedRevision": 1,
            ]),
            warnings: [],
            errors: []
        )
    }

    func relocateLocalSource(sourceId: String, newPath: String) async throws -> BridgeResponse {
        relocateCalls.append(RelocateCall(sourceId: sourceId, newPath: newPath))
        return BridgeResponse(
            protocolVersion: "1.0",
            requestId: "relocate",
            command: .relocateLocalSource,
            ok: true,
            data: AnyCodable([
                "sourceId": sourceId,
                "locator": newPath,
                "localPath": newPath,
                "availability": "available",
                "workspace": [
                    "summaries": [],
                    "availableTargets": [],
                ],
            ]),
            warnings: [],
            errors: []
        )
    }

    func restoreCollectionSources(collectionId: String, force: Bool) async throws -> BridgeResponse {
        restoreCalls.append(RestoreCall(collectionId: collectionId, force: force))
        if !restoreResponses.isEmpty {
            return restoreResponses.removeFirst()
        }
        return BridgeResponse(
            protocolVersion: "1.0",
            requestId: "restore",
            command: .restoreCollectionSources,
            ok: true,
            data: AnyCodable([:]),
            warnings: [],
            errors: []
        )
    }

    func importSource(
        locator: String,
        selectedSkills: [ImportSkillSelection],
        enabledTargets: [String],
        skillSelectionMode: ImportSkillSelectionMode,
        scope: ProjectScopeSelection,
        acknowledgeSecurityWarnings: Bool,
        localMode: String?
    ) async throws -> BridgeResponse {
        importedLocalModes.append(localMode)
        return BridgeResponse(
            protocolVersion: "1.0",
            requestId: "import",
            command: .importSource,
            ok: true,
            data: AnyCodable([
                "status": "ready",
                "workspace": [
                    "summaries": [],
                    "availableTargets": [],
                ],
            ]),
            warnings: [],
            errors: []
        )
    }
}

@MainActor
private final class Wave3BEmptyQueryStub: DesktopQueryTransporting {
    func list() async throws -> BridgeResponse {
        BridgeResponse(
            protocolVersion: "1.0",
            requestId: "list",
            command: .list,
            ok: true,
            data: AnyCodable(["summaries": [], "availableTargets": []]),
            warnings: [],
            errors: []
        )
    }
}

@MainActor
private final class Wave3BLocalFolderQueryStub: DesktopQueryTransporting {
    var previewLocalModes: [String?] = []

    func previewImportSource(locator: String, includeSecurityScan: Bool, localMode: String?) async throws -> BridgeResponse {
        previewLocalModes.append(localMode)
        return BridgeResponse(
            protocolVersion: "1.0",
            requestId: "preview",
            command: .previewImportSource,
            ok: true,
            data: AnyCodable([
                "status": "ready",
                "locator": locator,
                "localMode": localMode ?? "live",
                "duplicateLeafs": [
                    ["path": "dup/my-skill", "keptPath": "skills/my-skill"],
                ],
                "skills": [
                    [
                        "providerSkillId": "skills/my-skill",
                        "uiId": "my-skill",
                        "title": "My Skill",
                        "summary": "A local skill",
                        "selector": ["kind": "repoPath", "path": "skills/my-skill"],
                        "selectorAliases": ["my-skill"],
                    ],
                ],
                "selectedSkills": [
                    ["uiId": "my-skill"],
                ],
                "targets": [
                    ["id": "codex"],
                ],
                "enabledTargets": ["codex"],
            ]),
            warnings: [],
            errors: []
        )
    }
}

@MainActor
private final class Wave3BInlineSyncSpy: ICloudDriveStorageAdapter, PortableSyncBridgeGateway {
    var writes: [(files: [String: Data], deletions: [String])] = []

    func checkAvailability() async -> Result<URL, ICloudUnavailableReason> {
        .success(FileManager.default.temporaryDirectory)
    }

    func readBundle() async throws -> ICloudRemoteBundleReadResult {
        .empty
    }

    func writeBundle(
        files: [String: Data],
        deletedRelativePaths: [String],
        expectedRemoteToken: String?
    ) async throws {
        writes.append((files, deletedRelativePaths))
    }

    func exportPortableState() async throws -> PortableSyncSnapshotPayload {
        PortableSyncSnapshotPayload(
            contentDigest: "digest-1",
            revision: 1,
            files: ["preferences.json": Data("{}".utf8)]
        )
    }

    func confirmSyncCommit(expectedDigest: String, revision: Int) async throws {}

    func reconcileRemoteBundle(files: [String: Data]) async throws -> PortableSyncReconcileOutcome {
        PortableSyncReconcileOutcome(
            changed: false,
            mergedContentDigest: "digest-1",
            revision: 1,
            mergedFiles: files,
            deletedRelativePaths: [],
            summary: ""
        )
    }
}
