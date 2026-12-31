import Foundation

@MainActor
final class DesktopAppContainer {
    struct RouteNavigation {
        let showHome: () -> Void
        let showDetail: (String) -> Void
        let showImportPage: () -> Void
        let showVirtualGroupOrganizer: (String?) -> Void
        let showSettings: () -> Void
    }

    let runtime: DesktopRuntime
    let mainViewModel: MainViewModel
    let updater: DesktopAppUpdater
    let aiModelsViewModel: AIModelsViewModel
    let iCloudSyncCoordinator: ICloudSyncCoordinator
    let settingsViewModel: SettingsViewModel
    let groupTagController: GroupTagController
    let menuBarScreenState: MenuBarScreenState
    let importContainer: ImportScreenContainer
    let detailContainer: DetailScreenContainer
    let homeContainer: HomeScreenContainer
    let navigation: RouteNavigation
    let terminationCoordinator: ApplicationTerminationCoordinator

    init(
        runtime: DesktopRuntime? = nil,
        bridgeClient: BridgeClient = BridgeClient(),
        queryFacade: (any DesktopQueryTransporting)? = nil,
        commandFacade: (any DesktopCommandTransporting)? = nil
    ) {
        let resolvedQueryFacade = queryFacade ?? bridgeClient
        let resolvedCommandFacade = commandFacade ?? bridgeClient
        let mutationCoordinator = DesktopMutationCoordinator(commandFacade: resolvedCommandFacade)
        let resolvedRuntime = runtime ?? DesktopRuntime(
            dependencies: .live(query: resolvedQueryFacade, command: resolvedCommandFacade)
        )
        let groupTagStore = DesktopGroupTagStore()
        resolvedRuntime.state.groupTags.tagCollection = groupTagStore.loadTagCollection()

        let externalStateWatcher = AuthorityStateWatcher()
        let iCloudAdapter = ICloudDriveFileAdapter()
        let portableSyncGateway = BridgePortableSyncGateway(client: bridgeClient)
        let iCloudSyncCoordinator = ICloudSyncCoordinator(
            adapter: iCloudAdapter,
            gateway: portableSyncGateway,
            watcher: externalStateWatcher
        )
        self.iCloudSyncCoordinator = iCloudSyncCoordinator

        self.runtime = resolvedRuntime
        let mainViewModel = MainViewModel(
            bridgeClient: bridgeClient,
            queryFacade: resolvedQueryFacade,
            commandFacade: resolvedCommandFacade,
            mutationCoordinator: mutationCoordinator,
            externalStateWatcher: externalStateWatcher,
            syncCoordinator: iCloudSyncCoordinator
        )
        self.mainViewModel = mainViewModel
        let bundleURL = Bundle.main.bundleURL
        let updater = DesktopAppUpdater(
            currentVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev",
            releaseFeed: GitHubReleaseFeedAdapter(),
            archiveDownloader: ResumableURLSessionDownloadAdapter(),
            bundlePlatform: MacOSBundlePlatformAdapter(currentBundleURL: bundleURL),
            store: UserDefaultsUpdateStoreAdapter(),
            currentBundleURL: bundleURL,
            isProtectedOperationActive: { [weak mainViewModel] in
                mainViewModel?.hasActiveProtectedOperation ?? false
            }
        )
        self.updater = updater
        mainViewModel.onProtectedOperationStateChanged = { [weak updater] in
            updater?.notifyProtectedOperationStateChanged()
        }
        let aiModelsViewModel = AIModelsViewModel(
            commandFacade: bridgeClient,
            onConfigChanged: { [weak iCloudSyncCoordinator, weak externalStateWatcher] in
                externalStateWatcher?.recordCurrentFingerprint()
                iCloudSyncCoordinator?.notifyLocalAuthorityChanged()
            }
        )
        self.aiModelsViewModel = aiModelsViewModel
        let settingsViewModel = SettingsViewModel(
            state: resolvedRuntime.state,
            commandFacade: resolvedCommandFacade,
            cacheClient: bridgeClient,
            updater: updater,
            syncCoordinator: iCloudSyncCoordinator,
            aiModelsViewModel: aiModelsViewModel
        )
        self.settingsViewModel = settingsViewModel
        mainViewModel.onBootstrapPortableSync = { [weak settingsViewModel, weak aiModelsViewModel] in
            await settingsViewModel?.loadPortableSyncStatus()
            await aiModelsViewModel?.loadSnapshot()
        }
        mainViewModel.onSourcesImported = { [weak aiModelsViewModel, weak settingsViewModel, weak mainViewModel] importedSourceIds in
            guard !importedSourceIds.isEmpty, let aiModelsViewModel else { return }
            Task { @MainActor in
                if aiModelsViewModel.snapshot == .empty {
                    await aiModelsViewModel.loadSnapshot()
                }
                guard aiModelsViewModel.autoDraftNotesOnImport, aiModelsViewModel.hasWorkingProvider else {
                    return
                }
                let language = aiModelsViewModel.resolvedTargetLanguage(
                    for: settingsViewModel?.currentLanguage ?? .en
                )
                for sourceId in importedSourceIds {
                    guard !Task.isCancelled else { break }
                    do {
                        _ = try await aiModelsViewModel.fillMissingGroupNotes(
                            sourceId: sourceId,
                            language: language
                        )
                        mainViewModel?.reloadPrivateNotes()
                    } catch {
                        // Best-effort opt-in auto-draft; never disrupt import completion.
                    }
                }
            }
        }
        self.groupTagController = GroupTagController(
            state: resolvedRuntime.state,
            store: groupTagStore,
            sourceCanonicalRepo: { [weak mainViewModel] sourceId in
                mainViewModel?.sourceCanonicalRepo(for: sourceId)
            },
            sourceLocator: { [weak mainViewModel] sourceId in
                mainViewModel?.sourceLocator(for: sourceId)
            },
            collectionMemberSourceIds: { [weak mainViewModel] sourceId in
                mainViewModel?.collectionMemberSourceIds(for: sourceId) ?? []
            }
        )
        self.menuBarScreenState = MenuBarScreenState()
        self.importContainer = ImportScreenContainer(state: resolvedRuntime.state, mainViewModel: mainViewModel)
        self.detailContainer = DetailScreenContainer(
            state: resolvedRuntime.state,
            groupTagController: groupTagController,
            detailSnapshot: { [weak mainViewModel] sourceId in
                mainViewModel?.detailSnapshot(for: sourceId)
            },
            authorMemberSourceIds: { [weak mainViewModel] authorGroupId in
                mainViewModel?.authorGroupMemberSourceIds(for: authorGroupId) ?? []
            },
            groupDocument: { [weak mainViewModel] sourceId, documentId in
                await mainViewModel?.groupDocument(for: sourceId, documentId: documentId)
            },
            fallbackRow: { [weak mainViewModel] sourceId in
                mainViewModel?.sourceRows.first(where: { $0.id == sourceId })
            },
            toastPresenter: { [weak mainViewModel] style, message in
                mainViewModel?.presentToast(style: style, message: message)
            },
            shouldInspectDetail: { [weak mainViewModel] sourceId in
                mainViewModel?.shouldInspectDetail(for: sourceId) ?? false
            },
            isUpdatingCurrentGroup: { [weak mainViewModel] in
                mainViewModel?.isUpdatingCurrentGroup ?? false
            },
            selectSource: { [weak mainViewModel] sourceId in
                await mainViewModel?.selectSource(sourceId)
            },
            updateCurrentGroup: { [weak mainViewModel] in
                await mainViewModel?.updateCurrentGroup()
            },
            toggleAllSkills: { [weak mainViewModel] sourceId in
                await mainViewModel?.toggleAllSkills(sourceId: sourceId)
            },
            setSkillEnabled: { [weak mainViewModel] skillId, enabled, sourceId in
                await mainViewModel?.setSkillEnabled(skillId, enabled: enabled, sourceId: sourceId)
            },
            setSkillsEnabled: { [weak mainViewModel] skillIds, enabled, sourceId in
                await mainViewModel?.setSkillsEnabled(skillIds, enabled: enabled, sourceId: sourceId)
            },
            toggleAllTargets: { [weak mainViewModel] sourceId in
                await mainViewModel?.toggleAllTargets(sourceId: sourceId)
            },
            setTargetEnabled: { [weak mainViewModel] targetId, enabled, expectedCurrentEnabled, sourceId in
                await mainViewModel?.setTargetEnabled(
                    targetId,
                    enabled: enabled,
                    sourceId: sourceId,
                    expectedCurrentEnabled: expectedCurrentEnabled
                )
            },
            retryConfiguration: { [weak mainViewModel] sourceId in
                mainViewModel?.retryConfiguration(sourceId: sourceId)
            },
            securityScanProvider: { [weak mainViewModel] sourceId, leafId, refresh in
                await mainViewModel?.inspectSkillSecurity(sourceId: sourceId, leafId: leafId, refresh: refresh)
                    ?? .unavailable
            },
            saveSkillDocument: { sourceId, leafId, relativePath, openedContentHash, content in
                try await resolvedCommandFacade.saveSkillDocument(
                    sourceId: sourceId,
                    leafId: leafId,
                    relativePath: relativePath,
                    openedContentHash: openedContentHash,
                    content: content
                )
            },
            onPrivateNoteChanged: { [weak mainViewModel] in
                mainViewModel?.reloadPrivateNotes()
            },
            onRenameGroup: { [weak mainViewModel] sourceId, title, originalDisplayName in
                mainViewModel?.pendingDetailRename = PendingDetailRename(
                    sourceId: sourceId,
                    title: title,
                    originalDisplayName: originalDisplayName
                )
            },
            onEditVirtualGroupMembers: { [weak state = resolvedRuntime.state] groupId in
                state?.view.currentRoute = .virtualGroupOrganizer(selectedGroupId: groupId)
            },
            onUpdateLinkedSource: { [weak mainViewModel] linkedSourceId in
                await mainViewModel?.updateSource(linkedSourceId)
            },
            onRelocateLinkedSource: { [weak mainViewModel] linkedSourceId, newPath in
                _ = await mainViewModel?.relocateLocalSource(sourceId: linkedSourceId, newPath: newPath)
            },
            onDeleteLinkedSource: { [weak mainViewModel] linkedSourceId, disposition in
                await mainViewModel?.deleteSource(sourceId: linkedSourceId, disposition: disposition)
            },
            onOpenGroupDetail: { [weak state = resolvedRuntime.state, weak mainViewModel] targetGroupId in
                state?.view.currentRoute = .detail(sourceId: targetGroupId)
                Task { @MainActor in
                    await mainViewModel?.selectSource(targetGroupId)
                }
            },
            onUpgradeLegacyCollection: { [weak state = resolvedRuntime.state] collectionId in
                state?.view.currentRoute = .virtualGroupOrganizer(selectedGroupId: collectionId)
            },
            localGitAssociationForSource: { [weak mainViewModel] sourceId in
                mainViewModel?.localGitAssociationGroup(for: sourceId)
            },
            convertingLocalGitAssociationId: { [weak mainViewModel] in
                mainViewModel?.convertingLocalGitAssociationId
            },
            onConvertLocalGitAssociation: { [weak state = resolvedRuntime.state, weak mainViewModel] group in
                guard let outcome = await mainViewModel?.convertLocalGitAssociationGroup(group) else { return }
                if case .success(let result) = outcome {
                    state?.view.currentRoute = .detail(sourceId: result.targetSourceId)
                    await mainViewModel?.selectSource(result.targetSourceId)
                }
            },
            aiModelsViewModel: aiModelsViewModel,
            currentDesktopLanguage: { [weak settingsViewModel] in
                settingsViewModel?.currentLanguage ?? .en
            },
            onOpenAISettings: { [weak state = resolvedRuntime.state, weak settingsViewModel] in
                settingsViewModel?.shouldPresentAIModelsSheet = true
                state?.view.currentRoute = .settings
            }
        )
        let detailContainerRef = self.detailContainer
        mainViewModel.onPrivateNotesReloaded = { [weak detailContainerRef] in
            detailContainerRef?.notifyExternalPrivateNotesChanged()
        }
        self.homeContainer = HomeScreenContainer(
            state: resolvedRuntime.state,
            mainViewModel: mainViewModel,
            groupTagController: groupTagController,
            settingsViewModel: settingsViewModel,
            importContainer: importContainer,
            detailContainer: detailContainer
        )
        let homeContainerRef = self.homeContainer
        mainViewModel.onExternalStateRefreshed = { [weak aiModelsViewModel, weak homeContainerRef] in
            homeContainerRef?.reloadViewPreferences()
            await aiModelsViewModel?.loadSnapshot()
        }
        self.terminationCoordinator = ApplicationTerminationCoordinator(
            hasProtectedOperation: { [weak mainViewModel] in
                mainViewModel?.hasActiveProtectedOperation ?? false
            },
            hasCancellableHelper: { [weak bridgeClient] in
                bridgeClient?.hasActiveCancellableHelper ?? false
            },
            shutdownProtectedOperations: { [weak mainViewModel] in
                mainViewModel?.shutdownProtectedOperationsForTermination()
            },
            cancelActiveHelper: { [weak bridgeClient] in
                guard let bridgeClient else { return true }
                return await bridgeClient.cancelActiveHelperForTermination()
            },
            recoverInterruptedOperation: { [weak bridgeClient] in
                guard let bridgeClient else { return false }
                do {
                    _ = try await bridgeClient.bootstrap()
                    return true
                } catch {
                    return false
                }
            },
            cleanupInterruptedDisposableWork: { [weak bridgeClient] in
                guard let bridgeClient else { return false }
                do {
                    _ = try await bridgeClient.bootstrap()
                    return true
                } catch {
                    return false
                }
            },
            resumeProtectedOperations: { [weak mainViewModel, weak bridgeClient] in
                mainViewModel?.resumeProtectedOperationsAfterRecovery()
                bridgeClient?.resumeProtectedOperationsAfterRecovery()
            },
            enterRecoveryRequiredState: { [weak bridgeClient] in
                bridgeClient?.enterRecoveryRequiredState()
            }
        )
        updater.isTerminationBusy = { [weak terminationCoordinator = self.terminationCoordinator] in
            (terminationCoordinator?.phase ?? .idle) != .idle
        }
        self.navigation = RouteNavigation(
            showHome: { [weak state = resolvedRuntime.state] in
                state?.view.currentRoute = .home
            },
            showDetail: { [weak state = resolvedRuntime.state, weak mainViewModel] sourceId in
                state?.view.currentRoute = .detail(sourceId: sourceId)
                Task { @MainActor in
                    await mainViewModel?.selectSource(sourceId)
                }
            },
            showImportPage: { [weak state = resolvedRuntime.state] in
                state?.view.currentRoute = .importPage
            },
            showVirtualGroupOrganizer: { [weak state = resolvedRuntime.state] selectedGroupId in
                state?.view.currentRoute = .virtualGroupOrganizer(selectedGroupId: selectedGroupId)
            },
            showSettings: { [weak state = resolvedRuntime.state] in
                state?.view.currentRoute = .settings
            }
        )
    }
}
