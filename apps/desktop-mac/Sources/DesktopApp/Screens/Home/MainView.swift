import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum HomeSidebarChipTitleFormatter {
    static func displayTitle(_ title: String, showsHashPrefix: Bool) -> String {
        showsHashPrefix ? "#\(title)" : title
    }
}

private struct HomeSidebarTagReorderModifier: ViewModifier {
    let tagID: String?
    let onMoveTag: ((String, String, HomeTagMovePlacement) -> Void)?

    func body(content: Content) -> some View {
        guard let tagID, let onMoveTag else {
            return AnyView(content)
        }

        return AnyView(
            content
                .onDrag {
                    NSItemProvider(object: tagID as NSString)
                }
                .background {
                    GeometryReader { proxy in
                        Color.clear
                            .onDrop(
                                of: [.text],
                                delegate: HomeSidebarTagDropDelegate(
                                    targetTagID: tagID,
                                    targetWidth: proxy.size.width,
                                    onMoveTag: onMoveTag
                                )
                            )
                    }
                }
        )
    }
}

private struct HomeSidebarTagDropDelegate: DropDelegate {
    let targetTagID: String
    let targetWidth: CGFloat
    let onMoveTag: (String, String, HomeTagMovePlacement) -> Void

    func performDrop(info: DropInfo) -> Bool {
        guard let provider = info.itemProviders(for: [.text]).first else {
            return false
        }
        let placement: HomeTagMovePlacement = info.location.x < targetWidth / 2 ? .before : .after

        provider.loadItem(forTypeIdentifier: UTType.text.identifier, options: nil) { item, _ in
            let value: String?
            if let data = item as? Data {
                value = String(data: data, encoding: .utf8)
            } else if let string = item as? NSString {
                value = string as String
            } else {
                value = item as? String
            }

            guard let sourceTagID = value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !sourceTagID.isEmpty,
                  sourceTagID != targetTagID else {
                return
            }

            DispatchQueue.main.async {
                onMoveTag(sourceTagID, targetTagID, placement)
            }
        }
        return true
    }
}

private enum HomeSidebarAgentDragCoordinateSpace {
    static let name = "home-sidebar-agent-reorder"
}

private struct HomeSidebarChipFramePreferenceKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

private struct HomeSidebarAgentEventMonitor: NSViewRepresentable {
    let frames: [String: CGRect]
    let onDragChanged: (String, CGPoint) -> Void
    let onDragEnded: (String, CGPoint) -> Void

    func makeNSView(context: Context) -> AgentEventMonitorNSView {
        let view = AgentEventMonitorNSView()
        update(view)
        return view
    }

    func updateNSView(_ view: AgentEventMonitorNSView, context: Context) {
        update(view)
    }

    private func update(_ view: AgentEventMonitorNSView) {
        view.frames = frames
        view.onDragChanged = onDragChanged
        view.onDragEnded = onDragEnded
    }
}

private final class AgentEventMonitorNSView: NSView {
    var frames: [String: CGRect] = [:]
    var onDragChanged: ((String, CGPoint) -> Void)?
    var onDragEnded: ((String, CGPoint) -> Void)?

    private var localMonitor: Any?
    private var sourceAgentID: String?
    private var longPressWorkItem: DispatchWorkItem?
    private var isLongPressActive = false
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeMonitor()
        guard window != nil else { return }
        localMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            self?.handle(event)
            return event
        }
    }

    private func removeMonitor() {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }

    private func handle(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        switch event.type {
        case .leftMouseDown:
            guard sourceAgentID == nil,
                  let source = frames.first(where: { _, frame in
                      frame.minX...frame.maxX ~= point.x
                  })?.key else {
                return
            }
            sourceAgentID = source
            isLongPressActive = false
            longPressWorkItem?.cancel()
            let workItem = DispatchWorkItem { [weak self] in
                guard let self, self.sourceAgentID != nil else { return }
                self.isLongPressActive = true
            }
            longPressWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: workItem)
        case .leftMouseDragged:
            guard let sourceAgentID, isLongPressActive else { return }
            onDragChanged?(sourceAgentID, point)
        case .leftMouseUp:
            guard let sourceAgentID else { return }
            if isLongPressActive {
                onDragEnded?(sourceAgentID, point)
            }
            resetInteraction()
        default:
            break
        }
    }

    private func resetInteraction() {
        longPressWorkItem?.cancel()
        longPressWorkItem = nil
        sourceAgentID = nil
        isLongPressActive = false
    }
}

private struct HomeSidebarAgentReorderModifier: ViewModifier {
    let agentID: String?
    @Binding var activeAgentID: String?
    @Binding var activeTargetAgentID: String?
    @Binding var activePlacement: HomeTagMovePlacement
    @Binding var activeDragTranslation: CGSize
    let onMoveAgent: ((String, String, HomeTagMovePlacement) -> Void)?

    @State private var isTargeted = false
    @State private var placement: HomeTagMovePlacement = .before

    func body(content: Content) -> some View {
        guard let agentID, let onMoveAgent else {
            return AnyView(content)
        }

        return AnyView(
            content
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: HomeSidebarChipFramePreferenceKey.self,
                            value: [
                                agentID: proxy.frame(
                                    in: .named(HomeSidebarAgentDragCoordinateSpace.name)
                                )
                            ]
                        )
                    }
                }
                .background {
                    GeometryReader { proxy in
                        Color.clear
                            .onDrop(
                                of: [.text],
                                delegate: HomeSidebarAgentDropDelegate(
                                    targetAgentID: agentID,
                                    targetWidth: proxy.size.width,
                                    isTargeted: $isTargeted,
                                    placement: $placement,
                                    onMoveAgent: onMoveAgent
                                )
                            )
                    }
                }
                .offset(
                    x: activeAgentID == agentID ? activeDragTranslation.width : 0,
                    y: activeAgentID == agentID ? -6 : 0
                )
                .scaleEffect(activeAgentID == agentID ? 1.06 : 1)
                .shadow(
                    color: activeAgentID == agentID ? Color.black.opacity(0.22) : .clear,
                    radius: activeAgentID == agentID ? 8 : 0,
                    y: activeAgentID == agentID ? 5 : 0
                )
                .zIndex(activeAgentID == agentID ? 2 : 0)
                .overlay(alignment: placement == .before ? .leading : .trailing) {
                    if isTargeted {
                        Rectangle()
                            .fill(Color.accentColor)
                            .frame(width: 2)
                            .padding(.vertical, 2)
                    }
                }
                .overlay(alignment: activePlacement == .before ? .leading : .trailing) {
                    if activeTargetAgentID == agentID, activeAgentID != agentID {
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(width: 3, height: MainView.homeFilterPillHeight + 6)
                            .shadow(color: Color.accentColor.opacity(0.35), radius: 3)
                            .offset(x: activePlacement == .before ? -4 : 4)
                    }
                }
        )
    }
}

private struct HomeSidebarAgentDropDelegate: DropDelegate {
    let targetAgentID: String
    let targetWidth: CGFloat
    @Binding var isTargeted: Bool
    @Binding var placement: HomeTagMovePlacement
    let onMoveAgent: (String, String, HomeTagMovePlacement) -> Void

    func dropEntered(info: DropInfo) {
        isTargeted = true
        updatePlacement(for: info.location.x)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        updatePlacement(for: info.location.x)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        isTargeted = false
    }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted = false
        guard let provider = info.itemProviders(for: [.text]).first else {
            return false
        }
        let dropPlacement = placement

        provider.loadItem(forTypeIdentifier: UTType.text.identifier, options: nil) { item, _ in
            let value: String?
            if let data = item as? Data {
                value = String(data: data, encoding: .utf8)
            } else if let string = item as? NSString {
                value = string as String
            } else {
                value = item as? String
            }

            guard let sourceAgentID = value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !sourceAgentID.isEmpty,
                  sourceAgentID != "all",
                  sourceAgentID != targetAgentID
            else {
                return
            }

            DispatchQueue.main.async {
                onMoveAgent(sourceAgentID, targetAgentID, dropPlacement)
            }
        }
        return true
    }

    private func updatePlacement(for locationX: CGFloat) {
        placement = locationX < targetWidth / 2 ? .before : .after
    }
}

private struct PendingForceUnpackCollection: Identifiable, Equatable {
    let id: String
    let title: String
    let message: String
}

struct MainView: View {
    struct ImportSearchPrompt: Equatable {
        let leadingText: String
        let fixedText: String
        let trailingText: String

        var id: String {
            "\(leadingText)|\(fixedText)|\(trailingText)"
        }
    }

    private enum SearchFieldFocus: Hashable {
        case home
        case importPage
        case virtualGroupOrganizer
    }

    enum ImportSearchActionState: Equatable {
        case hidden
        case idle
        case submit
        case loading
        case resultCount(Int)
    }

    private enum HomeSidebarSectionID {
        static let status = "status"
        static let sourceType = "sourceType"
        static let tags = "tags"
        static let agents = "agents"
    }

    private struct HomeSidebarChipItem: Identifiable, Equatable {
        let id: String
        let title: String
        let count: Int?
        let accent: DesktopAccentColor?
        let showsHashPrefix: Bool
    }

    struct NavigationActions {
        let showHome: () -> Void
        let showDetail: (String) -> Void
        let showImportPage: () -> Void
        let showVirtualGroupOrganizer: (String?) -> Void
        let showUsage: () -> Void
        let showSettings: () -> Void
    }

    @Environment(\.locale) private var locale
    private let topBarTitleSize: CGFloat = 17

    @Bindable var viewModel: MainViewModel
    let homeContainer: HomeScreenContainer
    @Bindable var importScreenState: ImportScreenState
    @Bindable var homeViewModel: HomeViewModel
    @Bindable var settingsViewModel: SettingsViewModel
    let navigation: NavigationActions
    let importContainer: ImportScreenContainer
    let detailContainer: DetailScreenContainer

    @State private var updateButtonRotation: Double = 0
    @State private var isImportHeaderRefreshing = false
    @State private var importRefreshRotation: Double = 0
    @State private var projectToForget: String?
    @State private var searchFocusResetToken = 0
    @State private var isHomeSidebarVisible = true
    @State private var homeAgentDragFrames: [String: CGRect] = [:]
    @State private var activeHomeAgentDragID: String?
    @State private var activeHomeAgentDropTargetID: String?
    @State private var activeHomeAgentDropPlacement: HomeTagMovePlacement = .before
    @State private var activeHomeAgentDragTranslation: CGSize = .zero
    @State private var isEditCustomAgentPresented = false
    @State private var editingCustomAgentId: String?
    @State private var customAgentDraft = SettingsViewModel.CustomAgentDraft()
    @State private var customAgentErrors: [String: String] = [:]
    @State private var renameSourceId: String?
    @State private var renameDraft = ""
    @State private var renameOriginalDisplayName = ""
    @State private var pendingForceUnpackCollection: PendingForceUnpackCollection?
    @State private var isUpdateDetailPresented = false
    @State private var isLocalGitAssociationSheetPresented = false
    @State private var togglingTagBatchTargetId: String?
    @State private var agentCopyDialogMode: AgentCopyDialogMode?
    @State private var projectEditorDraft: ProjectEditorDraft?
    @State private var isSavingProjectEditor = false
    @State private var organizerSearchQuery = ""
    @State private var addSourceToGroupTarget: GroupCardModel?
    @State private var virtualGroupToDissolve: GroupCardModel?
    @State private var sourceToDelete: (sourceId: String, card: GroupCardModel)?
    @State private var homeScrollGate = HomeScrollInteractionGate()
    @FocusState private var focusedSearchField: SearchFieldFocus?
    private let importAutoPreviewLimit = 4

    init(
        viewModel: MainViewModel,
        homeContainer: HomeScreenContainer,
        navigation: NavigationActions,
        importScreenState: ImportScreenState,
        importContainer: ImportScreenContainer,
        detailContainer: DetailScreenContainer,
        homeViewModel: HomeViewModel,
        settingsViewModel: SettingsViewModel
    ) {
        self.viewModel = viewModel
        self.homeContainer = homeContainer
        self.navigation = navigation
        self.importScreenState = importScreenState
        self.importContainer = importContainer
        self.detailContainer = detailContainer
        self.homeViewModel = homeViewModel
        self.settingsViewModel = settingsViewModel
    }

    private var theme: DesktopThemeMode {
        settingsViewModel.currentThemeMode
    }

    private var accent: DesktopAccentColor {
        settingsViewModel.currentAccent
    }

    var body: some View {
        GeometryReader { proxy in
            let layout = LayoutMetrics(width: proxy.size.width)

            ZStack {
                AppTheme.pageBackground(for: theme)
                    .ignoresSafeArea()

                Group {
                    if isHomePage {
                        homeShell(layout: layout)
                    } else {
                        nonHomeShell(layout: layout)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if isEditCustomAgentPresented {
                    ZStack {
                        Color.black.opacity(theme == .dark ? 0.35 : 0.18)
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture {
                                closeCustomAgentEditor()
                            }

                        EditCustomAgentSheet(
                            title: L10n.string("settings.edit_custom_agent.title", locale: settingsViewModel.selectedLocale),
                            draft: $customAgentDraft,
                            errors: customAgentErrors,
                            theme: theme,
                            globalPathExample: AgentDisplayCatalog.mountPath(for: "codex"),
                            projectPathExample: AgentDisplayCatalog.projectPath(for: "codex") ?? ".agents/skills",
                            t: { L10n.string($0, locale: settingsViewModel.selectedLocale) },
                            onCancel: {
                                closeCustomAgentEditor()
                            },
                            onSave: {
                                let errors = settingsViewModel.upsertCustomAgent(
                                    customAgentDraft,
                                    editingId: editingCustomAgentId
                                )
                                customAgentErrors = errors
                                if errors.isEmpty {
                                    closeCustomAgentEditor()
                                }
                            }
                        )
                        .frame(maxWidth: 640)
                        .shadow(color: AppTheme.softShadow(for: theme), radius: 20, y: 10)
                    }
                    .transition(.opacity)
                    .zIndex(50)
                }

                if renameSourceId != nil {
                    ZStack {
                        Color.black.opacity(theme == .dark ? 0.35 : 0.18)
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture {
                                closeRenameDialog()
                            }

                        RenameSourceDialog(
                            draft: $renameDraft,
                            title: t("rename.dialog.title"),
                            saveTitle: t("rename.dialog.save"),
                            cancelTitle: t("rename.dialog.cancel"),
                            placeholder: renameOriginalDisplayName,
                            theme: theme,
                            accent: accent,
                            onCancel: {
                                closeRenameDialog()
                            },
                            onSave: {
                                saveRenameDialog()
                            }
                        )
                        .frame(maxWidth: 360)
                        .shadow(color: AppTheme.softShadow(for: theme), radius: 18, y: 8)
                    }
                    .transition(.opacity)
                    .zIndex(60)
                }

                if let copyMode = agentCopyDialogMode {
                    let anchorId = copyMode.anchorAgentId
                    let candidateIds: [String] = {
                        let others = viewModel.visibleTargetIds().filter { $0 != anchorId }
                        if case .importIntoSelected = copyMode {
                            let allScopeCards = viewModel.groupCards(matching: "")
                            let withGroups = others.filter { candidateId in
                                allScopeCards.contains { card in
                                    card.targets.first(where: { $0.id == candidateId })?.isEnabled == true
                                }
                            }
                            return withGroups.isEmpty ? others : withGroups
                        }
                        return others
                    }()
                    ZStack {
                        Color.black.opacity(theme == .dark ? 0.35 : 0.18)
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture {
                                agentCopyDialogMode = nil
                            }

                        CopyAgentConfigDialog(
                            mode: copyMode,
                            candidateAgentIds: candidateIds,
                            labelForAgent: { viewModel.importTargetLabel(for: $0) },
                            previewProvider: { sourceId, targetIds, replaceTarget in
                                viewModel.agentCopyPreview(
                                    fromAgentId: sourceId,
                                    toAgentIds: targetIds,
                                    replaceTarget: replaceTarget
                                )
                            },
                            isBusy: viewModel.isCopyingAgentConfiguration,
                            theme: theme,
                            accent: accent,
                            locale: locale,
                            onCancel: {
                                agentCopyDialogMode = nil
                            },
                            onConfirm: { fromId, toIds, conflictPolicy in
                                Task {
                                    let ok = await viewModel.copyAgentConfiguration(
                                        fromAgentId: fromId,
                                        toAgentIds: toIds,
                                        conflictPolicy: conflictPolicy
                                    )
                                    if ok {
                                        agentCopyDialogMode = nil
                                    }
                                }
                            }
                        )
                        .frame(maxWidth: 440)
                        .shadow(color: AppTheme.softShadow(for: theme), radius: 18, y: 8)
                    }
                    .transition(.opacity)
                    .zIndex(62)
                }

                if let target = sourceToDelete {
                    ZStack {
                        Color.black.opacity(theme == .dark ? 0.35 : 0.18)
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture {
                                sourceToDelete = nil
                            }

                        SourceDeleteConfirmationDialog(
                            card: target.card,
                            theme: theme,
                            accent: accent,
                            locale: locale,
                            onCancel: {
                                sourceToDelete = nil
                            },
                            onConfirm: { disposition in
                                sourceToDelete = nil
                                Task {
                                    await viewModel.deleteSource(
                                        sourceId: target.sourceId,
                                        disposition: disposition
                                    )
                                }
                            }
                        )
                        .frame(maxWidth: 380)
                        .shadow(color: AppTheme.softShadow(for: theme), radius: 18, y: 8)
                    }
                    .transition(.opacity)
                    .zIndex(64)
                }

                if projectEditorDraft != nil {
                    ZStack {
                        Color.black.opacity(theme == .dark ? 0.35 : 0.18)
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if !isSavingProjectEditor {
                                    projectEditorDraft = nil
                                }
                            }

                        ProjectEditorDialog(
                            draft: Binding(
                                get: { projectEditorDraft ?? ProjectEditorDraft(projectId: nil, title: "", projectPath: "") },
                                set: { projectEditorDraft = $0 }
                            ),
                            isBusy: isSavingProjectEditor,
                            theme: theme,
                            accent: accent,
                            locale: locale,
                            onCancel: {
                                projectEditorDraft = nil
                            },
                            onSave: {
                                guard let draft = projectEditorDraft else { return }
                                isSavingProjectEditor = true
                                Task {
                                    let ok = await viewModel.upsertProject(
                                        projectId: draft.projectId,
                                        projectPath: draft.projectPath,
                                        title: draft.title
                                    )
                                    isSavingProjectEditor = false
                                    if ok {
                                        projectEditorDraft = nil
                                    }
                                }
                            }
                        )
                        .frame(maxWidth: 440)
                        .shadow(color: AppTheme.softShadow(for: theme), radius: 18, y: 8)
                    }
                    .transition(.opacity)
                    .zIndex(63)
                }

                if let targetSource = addSourceToGroupTarget {
                    ZStack {
                        Color.black.opacity(theme == .dark ? 0.35 : 0.18)
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture {
                                addSourceToGroupTarget = nil
                            }

                        addToVirtualGroupDialog(sourceCard: targetSource)
                            .frame(maxWidth: 380)
                            .shadow(color: AppTheme.softShadow(for: theme), radius: 18, y: 8)
                    }
                    .transition(.opacity)
                    .zIndex(64)
                }

                MainToastOverlayView(viewModel: viewModel, theme: theme)
            }
        }
        .onChange(of: viewModel.pendingDetailRename) {
            if let request = viewModel.pendingDetailRename {
                beginRenameSource(
                    sourceId: request.sourceId,
                    title: request.title,
                    originalDisplayName: request.originalDisplayName
                )
                viewModel.pendingDetailRename = nil
            }
        }
        .tint(AppTheme.brand(for: accent))
        .modifier(CacheReviewPresentation(cache: settingsViewModel.cacheMaintenance))
        .sheet(isPresented: $isUpdateDetailPresented) {
            DesktopUpdateDetailView(
                viewModel: settingsViewModel,
                theme: theme,
                onClose: { isUpdateDetailPresented = false }
            )
            .environment(\.locale, locale)
        }
        .sheet(isPresented: $isLocalGitAssociationSheetPresented) {
            LocalGitAssociationSheet(
                groups: viewModel.localGitAssociationGroups,
                theme: theme,
                accent: accent,
                locale: locale,
                onConvertGroup: { group in
                    await viewModel.convertLocalGitAssociationGroup(group)
                },
                onClose: { isLocalGitAssociationSheetPresented = false }
            )
            .environment(\.locale, locale)
        }
        .confirmationDialog(
            t("project_scope.forget.confirm.title"),
            isPresented: Binding(
                get: { projectToForget != nil },
                set: { if !$0 { projectToForget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(t("project_scope.forget"), role: .destructive) {
                guard let projectId = projectToForget else { return }
                projectToForget = nil
                Task { await viewModel.forgetProject(projectId) }
            }
            Button(t("settings.action.cancel"), role: .cancel) {
                projectToForget = nil
            }
        }
        .confirmationDialog(
            t("virtual_group.dissolve.confirm.title"),
            isPresented: Binding(
                get: { virtualGroupToDissolve != nil },
                set: { if !$0 { virtualGroupToDissolve = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(t("virtual_group.action.dissolve"), role: .destructive) {
                guard let group = virtualGroupToDissolve else { return }
                virtualGroupToDissolve = nil
                Task { _ = await viewModel.dissolveVirtualGroup(groupId: group.id) }
            }
            Button(t("settings.action.cancel"), role: .cancel) {
                virtualGroupToDissolve = nil
            }
        } message: {
            Text(t("virtual_group.dissolve.confirm.message"))
        }
        .alert(
            t("group_card.action.unpack_collection.missing_title"),
            isPresented: Binding(
                get: { pendingForceUnpackCollection != nil },
                set: { if !$0 { pendingForceUnpackCollection = nil } }
            ),
            presenting: pendingForceUnpackCollection
        ) { item in
            Button(t("settings.action.cancel"), role: .cancel) {
                pendingForceUnpackCollection = nil
            }
            Button(t("group_card.action.unpack_collection.force_confirm"), role: .destructive) {
                pendingForceUnpackCollection = nil
                Task {
                    _ = await viewModel.restoreCollectionSources(collectionId: item.id, force: true)
                }
            }
        } message: { item in
            Text(t("group_card.action.unpack_collection.missing_message", item.title, item.message))
        }
        .onAppear {
            focusedSearchField = nil
            scheduleImplicitSearchFocusReset(for: homeViewModel.currentRoute)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await viewModel.refreshFromExternalStateChangeIfNeeded() }
        }
        .onChange(of: homeViewModel.currentRoute) { _, newValue in
            if !Self.shouldAutofocusSearchField(for: newValue) {
                focusedSearchField = nil
            }
            scheduleImplicitSearchFocusReset(for: newValue)
            switch newValue {
            case .importPage:
                Task {
                    await viewModel.loadImportPageIfNeeded()
                }
            default:
                break
            }
        }
        .background(WindowFirstResponderResetter(resetToken: searchFocusResetToken))
        .onChange(of: viewModel.isUpdatingCurrentGroup) { _, isUpdating in
            if isUpdating {
                withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                    updateButtonRotation = 360
                }
            } else {
                withAnimation(.easeInOut(duration: 0.28)) {
                    updateButtonRotation = 0
                }
            }
        }
    }

    private func topBar(layout: LayoutMetrics) -> some View {
        Group {
            if isHomePage, layout.isNarrowTopBar {
                let narrowSearchWidth = min(Self.headerSearchFieldWidth, max(140, layout.width - 390))
                VStack(alignment: .leading, spacing: 10) {
                    topBarTitleRow
                    HStack(spacing: 8) {
                        homeSearchField(width: narrowSearchWidth)
                        Spacer(minLength: 0)
                        homeGroupingModeSwitch
                        importButton
                        groupOrganizerButton
                        usageButton
                        homeUpdateButton
                        settingsButton
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(AppTheme.headerBackground(for: theme))
            } else if isHomePage {
                let wideSearchWidth = min(Self.headerSearchFieldWidth, max(160, layout.width - 650))
                HStack(spacing: 12) {
                    topBarTitleRow
                        .frame(width: Self.headerLeadingWidth, alignment: .leading)
                    homeSearchField(width: wideSearchWidth)
                    Spacer(minLength: 0)
                    homeGroupingModeSwitch
                    importButton
                    groupOrganizerButton
                    usageButton
                    homeUpdateButton
                    settingsButton
                }
                .padding(.horizontal, 16)
                .frame(height: 52)
                .background(AppTheme.headerBackground(for: theme))
            } else if isVirtualGroupOrganizerPage {
                HStack(spacing: 12) {
                    topBarTitleRow
                        .frame(width: Self.headerLeadingWidth, alignment: .leading)
                    organizerSearchField
                    Spacer(minLength: 0)
                    settingsButton
                }
                .padding(.leading, Self.nonHomeHeaderLeadingPadding)
                .padding(.trailing, Self.nonHomeHeaderTrailingPadding)
                .frame(height: 52)
                .background(AppTheme.headerBackground(for: theme))
            } else if isImportPage {
                let searchWidth = Self.importHeaderSearchWidth(
                    forWindowWidth: layout.width,
                    locale: locale,
                    includesSearchAction: importSearchActionState != .hidden
                )
                HStack(spacing: Self.importHeaderItemSpacing(forWindowWidth: layout.width)) {
                    topBarTitleRow
                        .frame(width: Self.importHeaderLeadingWidth(forWindowWidth: layout.width), alignment: .leading)
                    importSearchField(width: searchWidth)
                    if importSearchActionState != .hidden {
                        importSearchActionButton
                            .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    }
                    Spacer(minLength: 0)
                    importHeaderActions(forWindowWidth: layout.width)
                    importRefreshButton
                    settingsButton
                }
                .padding(.leading, Self.nonHomeHeaderLeadingPadding)
                .padding(.trailing, Self.nonHomeHeaderTrailingPadding)
                .frame(height: 52)
                .background(AppTheme.headerBackground(for: theme))
            } else if isSettingsPage {
                HStack(spacing: 10) {
                    topBarTitleRow
                        .frame(width: Self.headerLeadingWidth, alignment: .leading)
                    Spacer(minLength: 0)
                    settingsHeaderActions
                    settingsButton
                }
                .padding(.leading, Self.nonHomeHeaderLeadingPadding)
                .padding(.trailing, Self.nonHomeHeaderTrailingPadding)
                .frame(height: 52)
                .background(AppTheme.headerBackground(for: theme))
            } else if isUsagePage {
                HStack(spacing: 10) {
                    topBarTitleRow
                        .frame(width: Self.headerLeadingWidth, alignment: .leading)
                    Spacer(minLength: 0)
                    usageRefreshButton
                    settingsButton
                }
                .padding(.leading, Self.nonHomeHeaderLeadingPadding)
                .padding(.trailing, Self.nonHomeHeaderTrailingPadding)
                .frame(height: 52)
                .background(AppTheme.headerBackground(for: theme))
            } else {
                HStack(spacing: 10) {
                    topBarTitleRow
                        .frame(width: Self.headerLeadingWidth, alignment: .leading)
                    Spacer(minLength: 0)
                }
                .padding(.leading, Self.nonHomeHeaderLeadingPadding)
                .padding(.trailing, Self.nonHomeHeaderTrailingPadding)
                .frame(height: 52)
                .background(AppTheme.headerBackground(for: theme))
            }
        }
    }

    private func nonHomeShell(layout: LayoutMetrics) -> some View {
        VStack(spacing: 0) {
            topBar(layout: layout)
            pageContent(layout: layout)
        }
        .ignoresSafeArea(.container, edges: .top)
    }

    private var topBarTitleRow: some View {
        HStack(spacing: 10) {
            if isHomePage {
                headerLogoRow
            } else {
                toolbarIconButton(.back) {
                    if case .detail = homeViewModel.currentRoute, detailContainer.hasUnsavedEditingChanges {
                        detailContainer.requestLeaveWithUnsavedChanges {
                            navigation.showHome()
                        }
                    } else {
                        navigation.showHome()
                    }
                }

                Text(currentPageTitle)
                    .font(.system(size: topBarTitleSize, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
            }
        }
    }

    private var isHomePage: Bool {
        homeViewModel.currentRoute == .home
    }

    private var isImportPage: Bool {
        homeViewModel.currentRoute == .importPage
    }

    private var isVirtualGroupOrganizerPage: Bool {
        if case .virtualGroupOrganizer = homeViewModel.currentRoute {
            return true
        }
        return false
    }

    private var isSettingsPage: Bool {
        homeViewModel.currentRoute == .settings
    }

    private var isUsagePage: Bool {
        homeViewModel.currentRoute == .usage
    }

    private var headerLogoRow: some View {
        HStack(spacing: 8) {
            Button {
                openExternalURL("https://github.com/VintLin/skill-flow")
            } label: {
                Group {
                    if let icon = MenuBarIcon.image() {
                        Image(nsImage: icon)
                            .renderingMode(.template)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: 30, height: 30)
                            .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                    } else {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(AppTheme.textPrimary(for: theme))
                            .frame(width: 30, height: 30)
                            .overlay(
                                Text("SF")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(AppTheme.pageBackground(for: theme))
                            )
                    }
                }
            }
            .buttonStyle(.plain)

            Text(t("app.name"))
                .font(.system(size: topBarTitleSize, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private var searchField: some View {
        searchField(width: Self.headerSearchFieldWidth)
    }

    private func homeSearchField(width: CGFloat) -> some View {
        searchField(width: width)
    }

    private func searchField(width: CGFloat) -> some View {
        HStack(spacing: 8) {
            actionIcon(.search, size: 11)
                .foregroundStyle(AppTheme.textMuted(for: theme))
            ZStack(alignment: .leading) {
                if Self.shouldShowSearchPrompt(query: viewModel.searchQuery, isFocused: focusedSearchField == .home) {
                    Text(t("placeholder.home.search_group_author"))
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .textCase(.uppercase)
                        .allowsHitTesting(false)
                }

                TextField("", text: $viewModel.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .textCase(.uppercase)
                    .focused($focusedSearchField, equals: .home)
                    .onSubmit {
                        Task {
                            let handled = await homeContainer.handleHomeSearchSubmit(viewModel.searchQuery)
                            if handled {
                                focusedSearchField = nil
                            }
                        }
                    }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            searchClearButton(isVisible: Self.shouldShowSearchClearButton(query: viewModel.searchQuery)) {
                viewModel.searchQuery = ""
            }
        }
        .padding(.horizontal, 12)
        .frame(width: width, height: Self.headerSearchFieldHeight, alignment: .leading)
        .background(AppTheme.headerControlFill(for: theme))
        .shadow(color: AppTheme.controlShadow(for: theme), radius: 4, x: 0, y: 2)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private func importSearchField(width: CGFloat) -> some View {
        HStack(spacing: 8) {
            actionIcon(.search, size: 11)
                .foregroundStyle(AppTheme.textMuted(for: theme))
            ZStack(alignment: .leading) {
                if Self.shouldShowSearchPrompt(query: importScreenState.searchText, isFocused: focusedSearchField == .importPage) {
                    ImportSearchPromptRotatorView(
                        importScreenState: importScreenState,
                        locale: locale,
                        accent: accent,
                        theme: theme
                    )
                    .font(.system(size: 12, weight: .regular, design: .monospaced))
                    .allowsHitTesting(false)
                }

                TextField("", text: $importScreenState.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .regular, design: .monospaced))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .focused($focusedSearchField, equals: .importPage)
                    .onSubmit {
                        Task {
                            focusedSearchField = nil
                            await importContainer.submitSearch(importScreenState.searchText)
                        }
                    }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            searchClearButton(isVisible: Self.shouldShowSearchClearButton(query: importScreenState.searchText)) {
                Task {
                    await importContainer.clearSearch()
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(width: width, height: Self.headerSearchFieldHeight, alignment: .leading)
        .background(AppTheme.headerControlFill(for: theme))
        .shadow(color: AppTheme.controlShadow(for: theme), radius: 4, x: 0, y: 2)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private var importButton: some View {
        toolbarIconButton(.import) {
            Task {
                await homeContainer.showImportPage()
            }
        }
        .overlay(alignment: .topTrailing) {
            if !viewModel.externalSkillCandidates.isEmpty {
                Circle()
                    .fill(AppTheme.brand(for: accent, in: theme))
                    .frame(width: 7, height: 7)
                    .overlay {
                        Circle()
                            .stroke(AppTheme.headerBackground(for: theme), lineWidth: 1.5)
                    }
                    .offset(x: 2, y: -2)
                    .allowsHitTesting(false)
            }
        }
    }

    private var groupOrganizerButton: some View {
        toolbarIconButton(.groupEditor) {
            navigation.showVirtualGroupOrganizer(nil)
        }
        .help(t("virtual_group.organizer.title"))
    }

    private var organizerSearchField: some View {
        HStack(spacing: 8) {
            actionIcon(.search, size: 11)
                .foregroundStyle(AppTheme.textMuted(for: theme))
            ZStack(alignment: .leading) {
                if Self.shouldShowSearchPrompt(query: organizerSearchQuery, isFocused: focusedSearchField == .virtualGroupOrganizer) {
                    Text(t("virtual_group.organizer.search_placeholder"))
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .allowsHitTesting(false)
                }

                TextField("", text: $organizerSearchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .focused($focusedSearchField, equals: .virtualGroupOrganizer)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            searchClearButton(isVisible: Self.shouldShowSearchClearButton(query: organizerSearchQuery)) {
                organizerSearchQuery = ""
            }
        }
        .padding(.horizontal, 12)
        .frame(width: Self.headerSearchFieldWidth, height: Self.headerSearchFieldHeight, alignment: .leading)
        .background(AppTheme.headerControlFill(for: theme))
        .shadow(color: AppTheme.controlShadow(for: theme), radius: 4, x: 0, y: 2)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private func addToVirtualGroupDialog(sourceCard: GroupCardModel) -> some View {
        let catalog = viewModel.virtualGroupCatalog
        let groups = catalog.virtualGroups
        let memberCountByGroupId: [String: Int] = catalog.sources.reduce(into: [:]) { counts, source in
            for leaf in source.leafs {
                if let ownerId = leaf.ownerGroupId {
                    counts[ownerId, default: 0] += 1
                }
            }
        }
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(t("virtual_group.add_dialog.title"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                Text(t("virtual_group.add_dialog.subtitle", sourceCard.title))
                    .font(.system(size: 12))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
            }

            if groups.isEmpty {
                Text(t("virtual_group.add_dialog.empty"))
                    .font(.system(size: 12))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .padding(.vertical, 8)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(groups, id: \.id) { group in
                            Button {
                                addSourceToGroupTarget = nil
                                Task {
                                    _ = await viewModel.assignSourceToVirtualGroup(
                                        groupId: group.id,
                                        sourceId: sourceCard.id
                                    )
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Text(group.displayName)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                                        .lineLimit(1)
                                    Spacer(minLength: 6)
                                    Text("\(memberCountByGroupId[group.id, default: 0])")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(AppTheme.textMuted(for: theme))
                                    Image(systemName: "plus.circle")
                                        .font(.system(size: 13))
                                        .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 34)
                                .background(AppTheme.documentBlock(for: theme))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 220)
            }

            HStack(spacing: 8) {
                Button {
                    addSourceToGroupTarget = nil
                    navigation.showVirtualGroupOrganizer(nil)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                        Text(t("virtual_group.add_dialog.new_group"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.18 : 0.11))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                Button {
                    addSourceToGroupTarget = nil
                } label: {
                    Text(t("settings.action.cancel"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(AppTheme.documentBlock(for: theme))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .background(AppTheme.surface(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
        .task(id: sourceCard.id) {
            _ = await viewModel.loadVirtualGroupCatalog()
        }
    }

    private var usageButton: some View {
        toolbarIconButton(.usage) { navigation.showUsage() }
    }

    private func importHeaderActions(forWindowWidth width: CGFloat) -> some View {
        HStack(spacing: Self.importHeaderItemSpacing(forWindowWidth: width)) {
            importHeaderModeButton(
                titleKey: "import.mode.recommended",
                icon: .importRecommended,
                isSelected: importContainer.importPageMode == .recommended,
                badgeCount: 0
            ) {
                importContainer.setImportPageMode(.recommended)
            }
            importHeaderModeButton(
                titleKey: "import.mode.local_scan",
                icon: .importLocalScan,
                isSelected: importContainer.importPageMode == .localScan
                    && importContainer.localSubMode == .agentScan,
                badgeCount: importContainer.localDiscoveryBadgeCount
            ) {
                importContainer.selectAgentScanMode()
            }
            importHeaderModeButton(
                titleKey: "import.mode.local_import",
                icon: .importLocal,
                isSelected: importContainer.importPageMode == .localScan
                    && importContainer.localSubMode == .importFolder,
                badgeCount: 0
            ) {
                importContainer.selectLocalImportMode()
            }
        }
    }

    private func importHeaderModeButton(
        titleKey: String,
        icon: ActionIcon,
        isSelected: Bool,
        badgeCount: Int,
        action: @escaping () -> Void
    ) -> some View {
        return Button(action: action) {
            HStack(spacing: 7) {
                actionIcon(icon, size: 13)
                    .foregroundStyle(isSelected ? AppTheme.brand(for: accent, in: theme) : AppTheme.textPrimary(for: theme))
                Text(t(titleKey))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSelected ? AppTheme.brand(for: accent, in: theme) : AppTheme.textPrimary(for: theme))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.24 : 0.14))
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 11)
            .frame(height: Self.headerSearchFieldHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .desktopMotionButton(
            kind: isSelected ? .primary : .subtle,
            theme: theme,
            accent: accent,
            isEnabled: true
        )
        .background(AppTheme.headerControlFill(for: theme))
        .shadow(color: AppTheme.controlShadow(for: theme), radius: 4, x: 0, y: 2)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(
                    isSelected ? AppTheme.brand(for: accent, in: theme).opacity(0.45) : AppTheme.cardBorder(for: theme),
                    lineWidth: isSelected ? 1 : 0.5
                )
        }
    }

    private var importLocalButton: some View {
        Button {
            presentImportLocalDirectoryPanel()
        } label: {
            HStack(spacing: 7) {
                actionIcon(.importLocal, size: 13)
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                Text(t("import.local.button"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .frame(height: Self.headerSearchFieldHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(t("import.local.button.help"))
        .desktopMotionButton(kind: .subtle, theme: theme, accent: accent, isEnabled: true)
        .background(AppTheme.headerControlFill(for: theme))
        .shadow(color: AppTheme.controlShadow(for: theme), radius: 4, x: 0, y: 2)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private func presentImportLocalDirectoryPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = t("import.local.panel.prompt")

        guard panel.runModal() == .OK, let path = panel.url?.path else {
            return
        }

        Task {
            focusedSearchField = nil
            await importContainer.chooseLocalFolder(path)
        }
    }

    private func presentRelocateLocalFolderPanel(sourceId: String) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = t("group_card.action.locate_folder.panel_prompt")

        guard panel.runModal() == .OK, let path = panel.url?.path else {
            return
        }

        Task {
            _ = await viewModel.relocateLocalSource(sourceId: sourceId, newPath: path)
        }
    }

    private func unpackLegacyCollection(card: GroupCardModel) {
        Task {
            let outcome = await viewModel.restoreCollectionSources(collectionId: card.id, force: false)
            if case .missingOrigins(let message) = outcome {
                pendingForceUnpackCollection = PendingForceUnpackCollection(
                    id: card.id,
                    title: card.title,
                    message: message
                )
            }
        }
    }

    @ViewBuilder
    private var importSearchActionButton: some View {
        switch importSearchActionState {
        case .hidden:
            EmptyView()
        case .idle:
            searchActionButtonShell {
                EmptyView()
            }
        case .submit:
            Button {
                Task {
                    focusedSearchField = nil
                    await importContainer.submitSearch(importScreenState.searchText)
                }
            } label: {
                searchActionButtonShell {
                    actionIcon(.searchSubmitEnter, size: 14)
                        .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                }
            }
            .buttonStyle(.plain)
        case .loading:
            searchActionButtonShell {
                ProgressView()
                    .controlSize(.small)
                    .tint(AppTheme.brand(for: accent, in: theme))
            }
        case .resultCount(let count):
            searchActionButtonShell {
                Text("\(count)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(AppTheme.brand(for: accent, in: theme))
            }
        }
    }

    private func searchActionButtonShell<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(width: Self.headerSearchActionButtonSize, height: Self.headerSearchActionButtonSize)
            .background(AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.28 : 0.18))
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var importSearchActionState: ImportSearchActionState {
        let snapshot = importContainer.snapshot(locale: locale)
        return Self.importSearchActionState(
            isFocused: focusedSearchField == .importPage,
            query: importScreenState.searchText,
            searchPhase: snapshot?.searchPhase ?? .idle,
            resultCount: snapshot?.content.count ?? 0,
            submittedQuery: snapshot?.submittedQuery ?? ""
        )
    }

    private var homeUpdateButton: some View {
        Button {
            Task { await viewModel.updateAllGroupsFromHome() }
        } label: {
            Group {
                if viewModel.isUpdatingAnyGroup {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.75)
                } else {
                    actionIcon(.update, size: 14)
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                }
            }
            .frame(width: Self.toolbarButtonSize, height: Self.toolbarButtonSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .desktopMotionButton(kind: .icon, theme: theme, accent: accent, isEnabled: !viewModel.isUpdatingAnyGroup)
        .frame(width: Self.toolbarButtonSize, height: Self.toolbarButtonSize)
        .contentShape(Rectangle())
        .background(AppTheme.headerControlFill(for: theme))
        .shadow(color: AppTheme.controlShadow(for: theme), radius: 4, x: 0, y: 2)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
        .accessibilityLabel(toolbarIconLabel(.update))
    }

    private var importRefreshButton: some View {
        let isRealScanning = importContainer.importPageMode == .localScan
            && importContainer.localSubMode == .agentScan
            && isImportHeaderRefreshing
        return Button {
            triggerImportHeaderRefresh()
        } label: {
            Group {
                if isRealScanning {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.75)
                } else {
                    actionIcon(.update, size: 14)
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                        .rotationEffect(.degrees(importRefreshRotation))
                }
            }
            .frame(width: Self.toolbarButtonSize, height: Self.toolbarButtonSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .desktopMotionButton(kind: .icon, theme: theme, accent: accent, isEnabled: !isRealScanning)
        .frame(width: Self.toolbarButtonSize, height: Self.toolbarButtonSize)
        .contentShape(Rectangle())
        .background(AppTheme.headerControlFill(for: theme))
        .shadow(color: AppTheme.controlShadow(for: theme), radius: 4, x: 0, y: 2)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
        .disabled(isRealScanning)
        .help(t("import.local.rescan_help"))
        .accessibilityLabel(t("import.local.rescan_help"))
    }

    private func triggerImportHeaderRefresh() {
        withAnimation(.easeInOut(duration: 0.48)) {
            importRefreshRotation += 360
        }
        guard !isImportHeaderRefreshing else { return }
        if importContainer.importPageMode == .localScan && importContainer.localSubMode == .agentScan {
            Task {
                isImportHeaderRefreshing = true
                defer { isImportHeaderRefreshing = false }
                await importContainer.rescanLocalDiscovery()
            }
        } else if importContainer.importPageMode == .localScan
                    && importContainer.localSubMode == .importFolder,
                  importContainer.screenState.selectedFolderPath != nil {
            Task {
                isImportHeaderRefreshing = true
                defer { isImportHeaderRefreshing = false }
                await importContainer.refreshSelectedLocalFolder()
            }
        }
    }

    private var settingsButton: some View {
        toolbarIconButton(.settings) { navigation.showSettings() }
    }

    @ViewBuilder
    private var applicationUpdateIndicator: some View {
        AppUpdateIndicatorButton(
            snapshot: settingsViewModel.updateSnapshot,
            updater: settingsViewModel.updater,
            theme: theme,
            accent: accent,
            size: Self.toolbarButtonSize,
            locale: locale,
            allowDismiss: true,
            onOpen: { isUpdateDetailPresented = true }
        )
        .frame(width: Self.toolbarButtonSize, height: Self.toolbarButtonSize)
    }

    private var usageRefreshButton: some View {
        Button {
            Task { await viewModel.refreshUsageAnalytics() }
        } label: {
            HStack(spacing: 7) {
                actionIcon(.update, size: 13)
                Text(t("common.action.refresh"))
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(AppTheme.textPrimary(for: theme))
            .padding(.horizontal, 11)
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .desktopMotionButton(kind: .primary, theme: theme, accent: accent, isEnabled: true)
        .background(AppTheme.headerControlFill(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private var settingsHeaderActions: some View {
        settingsAddCustomAgentButton
    }

    private var settingsAddCustomAgentButton: some View {
        Button {
            beginAddCustomAgent()
        } label: {
            HStack(spacing: 7) {
                actionIcon(.plus, size: 13)
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                Text(t("settings.action.add_custom_agent"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 11)
            .frame(height: Self.headerSearchFieldHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .desktopMotionButton(kind: .subtle, theme: theme, accent: accent, isEnabled: true)
        .background(AppTheme.headerControlFill(for: theme))
        .shadow(color: AppTheme.controlShadow(for: theme), radius: 4, x: 0, y: 2)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private func beginAddCustomAgent() {
        customAgentDraft = settingsViewModel.customAgentDraft()
        customAgentErrors = [:]
        editingCustomAgentId = nil
        isEditCustomAgentPresented = true
    }

    private func beginEditCustomAgent(targetId: String) {
        customAgentDraft = settingsViewModel.customAgentDraft(editingId: targetId)
        customAgentErrors = [:]
        editingCustomAgentId = targetId
        isEditCustomAgentPresented = true
    }

    private func closeCustomAgentEditor() {
        editingCustomAgentId = nil
        customAgentErrors = [:]
        isEditCustomAgentPresented = false
    }

    private func beginRenameSource(_ card: GroupCardModel) {
        renameSourceId = card.id
        renameDraft = card.title
        renameOriginalDisplayName = card.originalDisplayName ?? card.title
    }

    private func beginRenameSource(sourceId: String, title: String, originalDisplayName: String) {
        renameSourceId = sourceId
        renameDraft = title
        renameOriginalDisplayName = originalDisplayName
    }

    private func closeRenameDialog() {
        renameSourceId = nil
        renameDraft = ""
    }

    private func saveRenameDialog() {
        guard let sourceId = renameSourceId else {
            return
        }
        let displayName = renameDraft
        closeRenameDialog()
        Task {
            await viewModel.renameSource(sourceId: sourceId, displayName: displayName)
        }
    }

    private var homeCardDisplayMode: GroupCardDisplayMode {
        Self.homeGroupCardDisplayMode(for: settingsViewModel.currentHomeCardDensity)
    }

    @ViewBuilder
    private func pageContent(layout: LayoutMetrics) -> some View {
        switch homeViewModel.currentRoute {
        case .home:
            configPage(layout: layout)
        case .importPage:
            ImportScreen(
                container: importContainer,
                screenState: importScreenState,
                gridColumnCount: layout.gridColumnCount,
                gridFrameWidth: layout.gridFrameWidth,
                theme: theme,
                accent: accent,
                onChooseLocalDirectory: {
                    presentImportLocalDirectoryPanel()
                }
            )
        case .virtualGroupOrganizer(let selectedGroupId):
            VirtualGroupOrganizerScreen(
                viewModel: viewModel,
                initialSelectedGroupId: selectedGroupId,
                searchQuery: $organizerSearchQuery,
                theme: theme,
                accent: accent,
                onOpenDetail: { groupId in
                    navigation.showDetail(groupId)
                }
            )
        case .usage:
            UsageScreen(
                viewModel: viewModel,
                theme: theme,
                accent: accent
            )
        case .settings:
            SettingsScreen(
                viewModel: settingsViewModel,
                theme: theme,
                detectedTargetIds: viewModel.detectedTargetIdsForSettings,
                routerSummaries: viewModel.routerSummariesByTarget,
                onRefreshRouterSummary: {
                    await viewModel.loadRouterSummary()
                },
                onOpenBackupsFolder: {
                    openBackupsFolder()
                },
                onEditCustomAgent: { targetId in
                    beginEditCustomAgent(targetId: targetId)
                }
            )
        case .detail:
            DetailScreen(
                container: detailContainer,
                sidebarWidth: layout.detailSidebarWidth,
                theme: theme,
                accent: accent,
                updateButtonRotation: updateButtonRotation
            )
        }
    }

    private func homeShell(layout: LayoutMetrics) -> some View {
        let homeTagSnapshot = homeContainer.homeTagSnapshot(locale: locale)
        let groupCards = viewModel.groupCards
        let visibleCards = homeContainer.visibleGroupCards(
            from: groupCards,
            snapshot: homeTagSnapshot
        )

        return HStack(alignment: .top, spacing: 0) {
            if isHomeSidebarVisible {
                homeSidebarColumn(homeTagSnapshot: homeTagSnapshot, groupCards: groupCards)
                    .frame(width: layout.homeSidebarWidth)
            }

            homeMainColumn(layout: layout, homeTagSnapshot: homeTagSnapshot, visibleCards: visibleCards, isSidebarVisible: isHomeSidebarVisible)
        }
        .ignoresSafeArea(.container, edges: .top)
    }

    private func homeMainColumn(
        layout: LayoutMetrics,
        homeTagSnapshot: GroupTagController.HomeSnapshot,
        visibleCards: [GroupCardModel],
        isSidebarVisible: Bool
    ) -> some View {
        VStack(spacing: 0) {
            homeMainHeader(layout: layout, isSidebarVisible: isSidebarVisible)
            homeContent(
                layout: layout,
                homeTagSnapshot: homeTagSnapshot,
                visibleCards: visibleCards,
                isSidebarVisible: isSidebarVisible
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func homeMainHeader(layout: LayoutMetrics, isSidebarVisible: Bool) -> some View {
        let mainColumnWidth = Self.homeMainColumnWidth(
            forWindowWidth: layout.width,
            isSidebarVisible: isSidebarVisible
        )
        let leadingPadding = isSidebarVisible
            ? Self.homeMainHeaderSidePadding
            : Self.homeCollapsedHeaderLeadingPadding
        let reservedPadding = leadingPadding + Self.homeMainHeaderSidePadding
        let searchWidth = Self.homeMainHeaderSearchWidth(
            forMainColumnWidth: mainColumnWidth,
            reservedHorizontalPadding: reservedPadding,
            includesSidebarToggle: !isSidebarVisible,
            includesUpdateIndicator: settingsViewModel.updateSnapshot.showsHeaderIndicator,
            includesGroupingSwitch: true
        )

        return HStack(spacing: Self.homeMainHeaderItemSpacing(includesSidebarToggle: !isSidebarVisible)) {
            if !isSidebarVisible {
                homeSidebarToggleButton
            }
            headerLogoRow
                .lineLimit(1)
                .frame(width: Self.homeMainHeaderBrandWidth, alignment: .leading)
            homeSearchField(width: searchWidth)
            Spacer(minLength: 0)
            applicationUpdateIndicator
            homeGroupingModeSwitch
            importButton
            groupOrganizerButton
            usageButton
            homeUpdateButton
            settingsButton
        }
        .padding(.leading, leadingPadding)
        .padding(.trailing, Self.homeMainHeaderSidePadding)
        .padding(.top, Self.homeTitlebarControlTopPadding)
        .frame(height: Self.homeSidebarHeaderHeight, alignment: .top)
        .background(AppTheme.headerBackground(for: theme))
    }

    private func configPage(layout: LayoutMetrics) -> some View {
        homeShell(layout: layout)
    }

    private func homeContent(
        layout: LayoutMetrics,
        homeTagSnapshot: GroupTagController.HomeSnapshot,
        visibleCards: [GroupCardModel],
        isSidebarVisible: Bool
    ) -> some View {
        let gridFrameWidth = Self.homeGridFrameWidth(
            forWindowWidth: layout.width,
            isSidebarVisible: isSidebarVisible
        )
        let selectedProjectId: String? = {
            if case .project(let projectId) = viewModel.selectedProjectScope {
                return projectId
            }
            return nil
        }()
        let selectedProjectItem = selectedProjectId.flatMap { projectId in
            let partitions = homeContainer.partitionedRecentProjectScopes()
            return (partitions.available + partitions.unavailable).first { $0.projectId == projectId }
        }
        let selectedAgentId = homeContainer.selectedHomeAgentFilterId()
        let selectedTagItem = homeTagSnapshot.selectedKey.flatMap { selectedKey in
            homeTagSnapshot.availableTags.first(where: { $0.id == selectedKey })
        }
        let hasContextBars = selectedProjectId != nil || selectedAgentId != nil || selectedTagItem != nil

        return VStack(spacing: 0) {
            if visibleCards.isEmpty && !hasContextBars {
                gridSection(
                    layout: layout,
                    homeTagSnapshot: homeTagSnapshot,
                    groupCards: visibleCards,
                    isSidebarVisible: isSidebarVisible
                )
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 12) {
                        if let projectId = selectedProjectId {
                            HStack {
                                Spacer(minLength: 0)
                                HomeProjectContextBar(
                                    projectTitle: selectedProjectItem?.title ?? projectId,
                                    projectPath: selectedProjectItem?.projectPath,
                                    summary: viewModel.projectScopeStatusByProjectId[projectId],
                                    isSyncing: viewModel.syncingProjectScopeId == projectId,
                                    theme: theme,
                                    accent: accent,
                                    locale: locale,
                                    onSync: {
                                        Task { await viewModel.syncProjectScope(projectId: projectId) }
                                    },
                                    onRefresh: {
                                        Task { await viewModel.refreshProjectScopeStatus(projectId: projectId) }
                                    }
                                )
                                .frame(maxWidth: gridFrameWidth, alignment: .leading)
                                Spacer(minLength: 0)
                            }
                            .task(id: projectId) {
                                await viewModel.refreshProjectScopeStatus(projectId: projectId)
                            }
                        }

                        if let agentId = selectedAgentId {
                            let scopeKey = viewModel.agentEffectiveCacheKey(
                                agentId: agentId,
                                scope: viewModel.currentProjectScope()
                            )
                            let otherTargets = viewModel.visibleTargetIds().filter { $0 != agentId }
                            let canExport = !otherTargets.isEmpty
                            let allScopeCards = viewModel.groupCards(matching: "")
                            let canImport = otherTargets.contains { otherId in
                                allScopeCards.contains { card in
                                    card.targets.first(where: { $0.id == otherId })?.isEnabled == true
                                }
                            }
                            HStack {
                                Spacer(minLength: 0)
                                HomeAgentContextBar(
                                    agentId: agentId,
                                    agentLabel: viewModel.importTargetLabel(for: agentId),
                                    groupCount: visibleCards.count,
                                    summary: viewModel.agentEffectiveSummary(for: agentId),
                                    routerSummary: settingsViewModel.skillRouterEnabled ? viewModel.routerSummariesByTarget[agentId] : nil,
                                    isLoading: viewModel.loadingAgentEffectiveKey == scopeKey,
                                    canExportConfiguration: canExport,
                                    canImportConfiguration: canImport,
                                    theme: theme,
                                    accent: accent,
                                    locale: locale,
                                    onExportConfiguration: {
                                        agentCopyDialogMode = .exportFromSelected(agentId: agentId)
                                    },
                                    onImportConfiguration: {
                                        agentCopyDialogMode = .importIntoSelected(agentId: agentId)
                                    },
                                    onClearFilter: {
                                        homeContainer.setSelectedHomeAgentFilter(nil)
                                    }
                                )
                                .frame(maxWidth: gridFrameWidth, alignment: .leading)
                                Spacer(minLength: 0)
                            }
                            .task(id: "\(scopeKey):\(visibleCards.count):\(settingsViewModel.skillRouterEnabled)") {
                                await viewModel.loadAgentEffectiveSummary(agentId: agentId)
                                if settingsViewModel.skillRouterEnabled {
                                    await viewModel.loadRouterSummary()
                                }
                            }
                        }

                        if let selectedTagItem {
                            let tagActionableSourceIds = viewModel.tagBatchActionableSourceIds(
                                from: visibleCards,
                                taggedSourceIdSet: homeTagSnapshot.visibleSourceIDSet
                            )
                            let tagTargets = viewModel.tagBatchTargetToggleItems(for: tagActionableSourceIds)
                            HStack {
                                Spacer(minLength: 0)
                                HomeTagContextBar(
                                    tag: selectedTagItem,
                                    actionableGroupCount: tagActionableSourceIds.count,
                                    targets: tagTargets,
                                    togglingTargetId: togglingTagBatchTargetId,
                                    isDisabled: !viewModel.isCurrentProjectScopeAvailable,
                                    theme: theme,
                                    accent: accent,
                                    locale: locale,
                                    onToggleTarget: { item in
                                        let nextEnabled = item.nextEnabledOnTap
                                        let sourceIds = tagActionableSourceIds
                                        Task {
                                            togglingTagBatchTargetId = item.id
                                            defer {
                                                if togglingTagBatchTargetId == item.id {
                                                    togglingTagBatchTargetId = nil
                                                }
                                            }
                                            await viewModel.setTargetEnabled(
                                                item.id,
                                                enabled: nextEnabled,
                                                sourceIds: sourceIds
                                            )
                                        }
                                    },
                                    onClearFilter: {
                                        homeContainer.setSelectedHomeTagFilterKey(nil)
                                    }
                                )
                                .frame(maxWidth: gridFrameWidth, alignment: .leading)
                                Spacer(minLength: 0)
                            }
                        }

                        if !viewModel.localGitAssociationGroups.isEmpty
                            && !viewModel.isLocalGitAssociationBannerDismissed
                            && selectedProjectId == nil
                            && selectedAgentId == nil {
                            HStack {
                                Spacer(minLength: 0)
                                HomeLocalGitAssociationBanner(
                                    groups: viewModel.localGitAssociationGroups,
                                    theme: theme,
                                    accent: accent,
                                    locale: locale,
                                    onReview: { isLocalGitAssociationSheetPresented = true },
                                    onDismiss: { viewModel.isLocalGitAssociationBannerDismissed = true }
                                )
                                .frame(maxWidth: gridFrameWidth, alignment: .leading)
                                Spacer(minLength: 0)
                            }
                        }

                        gridSection(
                            layout: layout,
                            homeTagSnapshot: homeTagSnapshot,
                            groupCards: visibleCards,
                            isSidebarVisible: isSidebarVisible
                        )
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.never)
                .onScrollPhaseChange { _, newPhase in
                    homeScrollGate.setScrolling(newPhase != .idle)
                }
                .onDisappear {
                    homeScrollGate.setScrolling(false)
                }
                .environment(\.homeScrollInteractionGate, homeScrollGate)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(groupTagEditorDismissTapArea)
    }

    private var groupTagEditorDismissTapArea: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture {
                NotificationCenter.default.post(name: .groupTagEditorDismissRequested, object: nil)
            }
    }

    private func gridSection(
        layout: LayoutMetrics,
        homeTagSnapshot: GroupTagController.HomeSnapshot,
        groupCards: [GroupCardModel],
        isSidebarVisible: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if groupCards.isEmpty {
                let loading = {
                    switch viewModel.loadState {
                    case .loading:
                        return true
                    default:
                        return false
                    }
                }()
                if loading {
                    loadingState
                } else {
                    emptyState(
                        title: t("home.empty.title"),
                        subtitle: t("home.empty.subtitle"),
                        chromed: false
                    )
                }
            } else {
                let displayedCards = homeContainer.homeGroupingMode == .author
                    ? homeContainer.cachedAuthorGroupedCards(from: groupCards, locale: locale)
                    : groupCards
                HStack {
                    Spacer(minLength: 0)
                    groupCardGrid(
                        cards: displayedCards,
                        layout: layout,
                        homeTagSnapshot: homeTagSnapshot,
                        isSidebarVisible: isSidebarVisible
                    )
                    .task(id: groupCards.map(\.id)) {
                        guard homeViewModel.currentRoute == .home else {
                            return
                        }
                        await viewModel.prefetchHomeGroupCardMetadataIfNeeded(groupCards.map(\.id))
                    }
                    .frame(maxWidth: Self.homeGridFrameWidth(forWindowWidth: layout.width, isSidebarVisible: isSidebarVisible), alignment: .center)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var homeGroupingModeSwitch: some View {
        HStack(spacing: 2) {
            homeGroupingModeButton(
                mode: .source,
                title: t("home.grouping.source"),
                symbol: "square.grid.2x2"
            )
            homeGroupingModeButton(
                mode: .author,
                title: t("home.grouping.author"),
                symbol: "person.2"
            )
        }
        .padding(3)
        .frame(height: Self.toolbarButtonSize)
        .background(AppTheme.headerControlFill(for: theme))
        .shadow(color: AppTheme.controlShadow(for: theme), radius: 4, x: 0, y: 2)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private func homeGroupingModeButton(
        mode: HomeGroupingMode,
        title: String,
        symbol: String
    ) -> some View {
        let isSelected = homeContainer.homeGroupingMode == mode
        let brandColor = AppTheme.brand(for: accent, in: theme)
        return Button {
            homeContainer.setHomeGroupingMode(mode)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? brandColor : AppTheme.textMuted(for: theme))
            .padding(.horizontal, 8)
            .frame(maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected ? brandColor.opacity(theme == .dark ? 0.22 : 0.14) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }

    private func groupCardGrid(
        cards: [GroupCardModel],
        layout: LayoutMetrics,
        homeTagSnapshot: GroupTagController.HomeSnapshot,
        isSidebarVisible: Bool
    ) -> some View {
        LazyVGrid(columns: homeGridColumns(for: layout, isSidebarVisible: isSidebarVisible), spacing: 12) {
            ForEach(cards) { card in
                homeGroupCardView(for: card, homeTagSnapshot: homeTagSnapshot)
            }
        }
    }

    private func homeGroupCardView(
        for card: GroupCardModel,
        homeTagSnapshot: GroupTagController.HomeSnapshot
    ) -> some View {
        let isMultiRepoAuthorGroup = card.isAuthorGroup && card.memberSourceIds.count > 1
        let primarySourceId = card.effectiveSourceIds.first ?? card.id
        let resolvedTagItems = resolvedGroupTags(
            for: card,
            isMultiRepoAuthorGroup: isMultiRepoAuthorGroup,
            primarySourceId: primarySourceId,
            homeTagSnapshot: homeTagSnapshot
        )
        let isUpdating = card.effectiveSourceIds.contains {
            viewModel.isUpdatingSource($0) && !viewModel.isQueuedUpdateSource($0)
        }
        let isQueued = card.effectiveSourceIds.contains {
            viewModel.isQueuedUpdateSource($0)
        }
        let onRenameAction: (() -> Void)? = isMultiRepoAuthorGroup ? nil : {
            if card.isAuthorGroup,
               let rawCard = viewModel.groupCards.first(where: { $0.id == primarySourceId }) {
                beginRenameSource(rawCard)
            } else {
                beginRenameSource(card)
            }
        }
        let onDeleteAction: () -> Void = {
            guard !isMultiRepoAuthorGroup else { return }
            let targetCard: GroupCardModel
            if card.isAuthorGroup,
               let rawCard = viewModel.groupCards.first(where: { $0.id == primarySourceId }) {
                targetCard = rawCard
            } else {
                targetCard = card
            }
            sourceToDelete = (sourceId: primarySourceId, card: targetCard)
        }
        let onRelocateAction: (() -> Void)? = (!isMultiRepoAuthorGroup && card.isMissingAvailability)
            ? { presentRelocateLocalFolderPanel(sourceId: primarySourceId) }
            : nil
        let onCreateTagAction: ((String, DesktopAccentColor?) -> GroupTagMutationResult)? = { title, itemAccent in
            if isMultiRepoAuthorGroup {
                return homeContainer.addCustomTag(title, accent: itemAccent, toSourceIds: card.memberSourceIds, locale: locale)
            }
            return homeContainer.addCustomTag(title, accent: itemAccent, toSourceId: primarySourceId, locale: locale)
        }
        let onDeleteTagAction: ((String) -> Void)? = { tagID in
            if isMultiRepoAuthorGroup {
                homeContainer.removeCustomTag(tagID, fromSourceIds: card.memberSourceIds, locale: locale)
            } else {
                homeContainer.removeCustomTag(tagID, fromSourceId: primarySourceId, locale: locale)
            }
        }
        let tagSuggestions = isMultiRepoAuthorGroup
            ? homeContainer.tagSuggestions(forSourceIds: card.memberSourceIds, locale: locale)
            : (homeTagSnapshot.suggestionsBySourceID[primarySourceId] ?? [])
        let canCreateTag = isMultiRepoAuthorGroup
            ? homeContainer.canAddTag(forSourceIds: card.memberSourceIds, locale: locale)
            : resolvedTagItems.count < GroupTagController.maximumTagCount

        return SharedGroupCard(
            card: card,
            theme: theme,
            accent: accent,
            displayMode: homeCardDisplayMode,
            clickPolicy: .home,
            skillsCollapsed: false,
            isUpdating: isUpdating,
            isQueued: isQueued,
            onOpen: {
                navigation.showDetail(isMultiRepoAuthorGroup ? card.id : primarySourceId)
            },
            onRename: onRenameAction,
            onUpdate: {
                Task {
                    if isMultiRepoAuthorGroup {
                        await viewModel.updateSources(card.memberSourceIds)
                    } else {
                        await viewModel.updateSource(primarySourceId)
                    }
                }
            },
            onTogglePinned: {
                Task {
                    if isMultiRepoAuthorGroup {
                        await viewModel.togglePinned(sourceIds: card.memberSourceIds)
                    } else {
                        await viewModel.togglePinned(sourceId: primarySourceId)
                    }
                }
            },
            canDelete: !isMultiRepoAuthorGroup && !card.isVirtualGroup && !card.isLegacyFrozenCollection,
            onDelete: onDeleteAction,
            onToggleSkill: { skillId, enabled in
                let ownerSourceId = card.skills.first(where: { $0.id == skillId })?.sourceId ?? primarySourceId
                Task { await viewModel.setSkillEnabled(skillId, enabled: enabled, sourceId: ownerSourceId) }
            },
            onToggleAllSkills: {
                Task {
                    if isMultiRepoAuthorGroup {
                        await viewModel.setAllSkillsEnabled(card.skillSelection != .full, sourceIds: card.memberSourceIds)
                    } else {
                        await viewModel.toggleAllSkills(sourceId: primarySourceId)
                    }
                }
            },
            onToggleTarget: { targetId, enabled, expectedCurrentEnabled in
                Task {
                    if isMultiRepoAuthorGroup {
                        await viewModel.setTargetEnabled(targetId, enabled: enabled, sourceIds: card.memberSourceIds)
                    } else {
                        await viewModel.setTargetEnabled(
                            targetId,
                            enabled: enabled,
                            sourceId: primarySourceId,
                            expectedCurrentEnabled: expectedCurrentEnabled
                        )
                    }
                }
            },
            onToggleAllTargets: {
                Task {
                    if isMultiRepoAuthorGroup {
                        await viewModel.setAllTargetsEnabled(card.targetSelection != .full, sourceIds: card.memberSourceIds)
                    } else {
                        await viewModel.toggleAllTargets(sourceId: primarySourceId)
                    }
                }
            },
            onRelocateLocalFolder: onRelocateAction,
            onUnpackCollection: card.isLegacyFrozenCollection
                ? { unpackLegacyCollection(card: card) }
                : nil,
            onEditVirtualGroupMembers: card.isVirtualGroup
                ? { navigation.showVirtualGroupOrganizer(card.id) }
                : nil,
            onDissolveVirtualGroup: card.isVirtualGroup
                ? { virtualGroupToDissolve = card }
                : nil,
            onAddToVirtualGroup: (!card.isAuthorGroup && card.canJoinVirtualGroup)
                ? { addSourceToGroupTarget = card }
                : nil,
            onUpgradeLegacyCollection: card.isLegacyFrozenCollection
                ? { navigation.showVirtualGroupOrganizer(card.id) }
                : nil,
            onRetryConfiguration: {
                viewModel.retryConfiguration(sourceId: isMultiRepoAuthorGroup ? card.id : primarySourceId)
            },
            groupTagItems: resolvedTagItems,
            groupTagSuggestions: tagSuggestions,
            canCreateGroupTag: canCreateTag,
            canDeleteGroupTags: !resolvedTagItems.isEmpty,
            onCreateGroupTag: onCreateTagAction,
            onDeleteGroupTag: onDeleteTagAction,
            onSelectGroupTag: { item in
                homeContainer.setSelectedHomeTagFilterKey(item.id)
            }
        )
        .equatable()
    }

    private func resolvedGroupTags(
        for card: GroupCardModel,
        isMultiRepoAuthorGroup: Bool,
        primarySourceId: String,
        homeTagSnapshot: GroupTagController.HomeSnapshot
    ) -> [GroupTagDisplayItem] {
        guard isMultiRepoAuthorGroup else {
            return homeTagSnapshot.tagsBySourceID[primarySourceId] ?? []
        }
        var seenIds = Set<String>()
        var combined: [GroupTagDisplayItem] = []
        for memberId in card.memberSourceIds {
            for item in homeTagSnapshot.tagsBySourceID[memberId] ?? [] {
                if seenIds.insert(item.id).inserted {
                    combined.append(item)
                }
            }
        }
        return combined
    }

    private var loadingState: some View {
        VStack(spacing: 10) {
            ProgressView()
                .controlSize(.regular)
            Text(t("common.loading.groups"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
        }
        .frame(maxWidth: .infinity, minHeight: 220)
    }

    private var currentPageTitle: String {
        switch homeViewModel.currentRoute {
        case .home:
            return t("page.home.title")
        case .importPage:
            return t("page.import.title")
        case .virtualGroupOrganizer:
            return t("virtual_group.organizer.title")
        case .usage:
            return t("page.usage.title")
        case .settings:
            return t("page.settings.title")
        case .detail:
            return t("page.detail.title")
        }
    }

    static func topBarShowsSearch(for route: DesktopRoute) -> Bool {
        switch route {
        case .home, .importPage, .virtualGroupOrganizer:
            return true
        case .usage, .settings, .detail:
            return false
        }
    }

    static func shouldAutofocusSearchField(for route: DesktopRoute) -> Bool {
        switch route {
        case .home, .importPage, .virtualGroupOrganizer, .usage, .settings, .detail:
            return false
        }
    }

    static func shouldClearImplicitSearchFocusOnAppear(for route: DesktopRoute) -> Bool {
        topBarShowsSearch(for: route) && !shouldAutofocusSearchField(for: route)
    }

    nonisolated static let headerSearchFieldWidth: CGFloat = 384
    nonisolated static let headerSearchFieldHeight: CGFloat = 34
    nonisolated static let headerSearchActionButtonSize: CGFloat = headerSearchFieldHeight
    static func importPromptLeadingWidth(for locale: Locale) -> CGFloat {
        measuredPromptWidth(for: importSearchPrompts(locale: locale).map(\.leadingText))
    }

    static func importPromptTrailingWidth(for locale: Locale) -> CGFloat {
        measuredPromptWidth(for: importSearchPrompts(locale: locale).map(\.trailingText))
    }

    static func shouldShowSearchPrompt(query: String, isFocused: Bool) -> Bool {
        query.isEmpty && !isFocused
    }

    static func shouldShowSearchClearButton(query: String) -> Bool {
        !query.isEmpty
    }

    private func scheduleImplicitSearchFocusReset(for route: DesktopRoute) {
        guard Self.shouldClearImplicitSearchFocusOnAppear(for: route) else {
            return
        }

        searchFocusResetToken += 1
    }

    static func importSearchActionState(
        isFocused: Bool,
        query: String,
        searchPhase: ImportLoadPhase,
        resultCount: Int,
        submittedQuery: String
    ) -> ImportSearchActionState {
        if case .loading = searchPhase {
            return .loading
        }
        if isFocused {
            return .submit
        }
        if !submittedQuery.isEmpty {
            return .resultCount(resultCount)
        }
        return .hidden
    }

    static func importSearchPrompts(locale: Locale) -> [ImportSearchPrompt] {
        [
            ImportSearchPrompt(
                leadingText: L10n.string("import.search.prompt.1.leading", locale: locale),
                fixedText: L10n.string("import.search.prompt.fixed_input", locale: locale),
                trailingText: L10n.string("import.search.prompt.1.trailing", locale: locale)
            ),
            ImportSearchPrompt(
                leadingText: L10n.string("import.search.prompt.2.leading", locale: locale),
                fixedText: L10n.string("import.search.prompt.fixed_input", locale: locale),
                trailingText: L10n.string("import.search.prompt.2.trailing", locale: locale)
            ),
            ImportSearchPrompt(
                leadingText: L10n.string("import.search.prompt.3.leading", locale: locale),
                fixedText: L10n.string("import.search.prompt.fixed_input", locale: locale),
                trailingText: L10n.string("import.search.prompt.3.trailing", locale: locale)
            ),
        ]
    }

    private static func measuredPromptWidth(for texts: [String]) -> CGFloat {
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let measured = texts.map { text in
            ceil((text as NSString).size(withAttributes: [.font: font]).width)
        }
        return (measured.max() ?? 0) + 4
    }

    private func openPath(_ path: String) {
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.open(url)
    }

    private func openBackupsFolder() {
        let backupsURL = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".skillflow", isDirectory: true)
            .appendingPathComponent("backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: backupsURL, withIntermediateDirectories: true)
        NSWorkspace.shared.open(backupsURL)
    }

    private func openExternalURL(_ rawValue: String) {
        guard let url = URL(string: rawValue) else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    private func emptyState(title: String, subtitle: String, chromed: Bool = true) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
            Text(subtitle)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(AppTheme.textMuted(for: theme))
        }
        .frame(maxWidth: .infinity, minHeight: 200)
        .modifier(EmptyStateChrome(theme: theme, enabled: chromed))
    }

    private func homeGridColumns(for layout: LayoutMetrics, isSidebarVisible: Bool) -> [GridItem] {
        Array(
            repeating: GridItem(.fixed(304), spacing: 14),
            count: Self.homeGridColumnCount(forWindowWidth: layout.width, isSidebarVisible: isSidebarVisible)
        )
    }

    private func homeSidebar(
        homeTagSnapshot: GroupTagController.HomeSnapshot,
        groupCards: [GroupCardModel]
    ) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                let homeAgentOptions = homeAgentChipItems(groupCards: groupCards)
                let rawHomeAgentFilterId = homeContainer.selectedHomeAgentFilterId()
                let selectedHomeAgentFilterId = rawHomeAgentFilterId.flatMap { raw in
                    homeAgentOptions.contains { $0.id == raw } ? raw : nil
                }

                homeSidebarChipSection(sectionId: HomeSidebarSectionID.status, title: t("home.sidebar.status"), options: homeStatusChipItems(groupCards: groupCards), selectedId: homeContainer.selectedHomeStatusFilterId()) { optionId in
                    homeContainer.setSelectedHomeStatusFilter(optionId)
                }

                let tagOptions = homeTagChipItems(snapshot: homeTagSnapshot, groupCards: groupCards)
                homeSidebarChipSection(
                    sectionId: HomeSidebarSectionID.tags,
                    title: t("home.sidebar.tags"),
                    options: tagOptions,
                    selectedId: homeTagSnapshot.selectedKey ?? "all",
                    onSelect: { optionId in
                        homeContainer.setSelectedHomeTagFilterKey(optionId == "all" ? nil : optionId)
                    },
                    onMoveTag: { sourceTagID, targetTagID, placement in
                        homeContainer.moveHomeTag(
                            sourceTagID: sourceTagID,
                            targetTagID: targetTagID,
                            placement: placement,
                            visibleTagIDs: tagOptions.filter { $0.id != "all" }.map(\.id)
                        )
                    },
                    headerAction: homeContainer.hasCustomHomeTagOrder()
                        ? { homeContainer.resetHomeTagOrder() }
                        : nil,
                    headerActionHelp: t("home.sidebar.tags.reset_order")
                )

                let visibleAgentTargetIds = homeAgentOptions.filter { $0.id != "all" }.map(\.id)
                homeSidebarChipSection(
                    sectionId: HomeSidebarSectionID.agents,
                    title: t("home.sidebar.agents"),
                    options: homeAgentOptions,
                    selectedId: selectedHomeAgentFilterId ?? "all",
                    onSelect: { optionId in
                        homeContainer.setSelectedHomeAgentFilter(optionId == "all" ? nil : optionId)
                    },
                    onMoveAgent: { sourceAgentID, targetAgentID, placement in
                        homeContainer.moveHomeAgent(
                            sourceId: sourceAgentID,
                            targetId: targetAgentID,
                            placement: placement,
                            visibleTargetIds: visibleAgentTargetIds
                        )
                    }
                )

                homeSidebarChipSection(sectionId: HomeSidebarSectionID.sourceType, title: t("home.sidebar.source_type"), options: homeSourceTypeChipItems(groupCards: groupCards), selectedId: homeContainer.selectedHomeSourceTypeFilterId()) { optionId in
                    homeContainer.setSelectedHomeSourceTypeFilter(optionId)
                }

                homeSidebarProjectSection(groupCards: groupCards)
            }
            .padding(.horizontal, Self.homeSidebarHorizontalPadding)
            .padding(.top, 16)
            .padding(.bottom, 18)
        }
        .scrollIndicators(.never)
    }

    private func homeSidebarColumn(
        homeTagSnapshot: GroupTagController.HomeSnapshot,
        groupCards: [GroupCardModel]
    ) -> some View {
        VStack(spacing: 0) {
            homeSidebarHeader
            homeSidebar(homeTagSnapshot: homeTagSnapshot, groupCards: groupCards)
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(AppTheme.surface(for: theme))
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(AppTheme.cardBorder(for: theme))
                .frame(width: 0.5)
        }
    }

    private var homeSidebarHeader: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            homeSidebarToggleButton
        }
        .frame(height: Self.homeSidebarToggleButtonSize, alignment: .top)
        .padding(.horizontal, Self.homeSidebarHorizontalPadding)
        .padding(.top, Self.homeTitlebarControlTopPadding)
        .frame(height: Self.homeSidebarHeaderHeight, alignment: .top)
    }

    private var homeSidebarToggleButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                isHomeSidebarVisible.toggle()
            }
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: Self.homeSidebarToggleButtonSize, height: Self.homeSidebarToggleButtonSize)
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t(isHomeSidebarVisible ? "home.sidebar.hide" : "home.sidebar.show"))
    }

    private func homeStatusChipItems(groupCards: [GroupCardModel]) -> [HomeSidebarChipItem] {
        homeContainer.homeStatusFilterOptions(from: groupCards).map { option in
            HomeSidebarChipItem(
                id: option.id,
                title: option.id == "pinned" ? t("home.sidebar.pinned") : t("home.sidebar.all"),
                count: option.count,
                accent: nil,
                showsHashPrefix: false
            )
        }
    }

    private func homeSourceTypeChipItems(groupCards: [GroupCardModel]) -> [HomeSidebarChipItem] {
        homeContainer.homeSourceTypeFilterOptions(from: groupCards).map { option in
            let title: String
            switch option.id {
            case "local":
                title = t("home.sidebar.local")
            case "remote":
                title = t("home.sidebar.remote")
            case "collection":
                title = t("home.sidebar.collection")
            default:
                title = t("home.sidebar.all")
            }
            return HomeSidebarChipItem(id: option.id, title: title, count: option.count, accent: nil, showsHashPrefix: false)
        }.sorted { left, right in
            if left.id == "all" { return true }
            if right.id == "all" { return false }
            let leftCount = left.count ?? 0
            let rightCount = right.count ?? 0
            if leftCount != rightCount {
                return leftCount > rightCount
            }
            return left.title.localizedCaseInsensitiveCompare(right.title) == .orderedAscending
        }
    }

    private func homeTagChipItems(
        snapshot: GroupTagController.HomeSnapshot,
        groupCards: [GroupCardModel]
    ) -> [HomeSidebarChipItem] {
        let all = HomeSidebarChipItem(id: "all", title: t("home.sidebar.all"), count: groupCards.count, accent: accent, showsHashPrefix: true)
        return [all] + snapshot.availableTags.map { item in
            HomeSidebarChipItem(id: item.id, title: item.title, count: snapshot.tagCountsByID[item.id], accent: item.accent, showsHashPrefix: true)
        }
    }

    private func homeAgentChipItems(groupCards: [GroupCardModel]) -> [HomeSidebarChipItem] {
        let options = homeContainer.homeAgentFilterOptions(from: groupCards)
        let all = HomeSidebarChipItem(id: "all", title: t("home.sidebar.all"), count: groupCards.count, accent: nil, showsHashPrefix: false)
        return [all] + options.map { option in
            HomeSidebarChipItem(id: option.id, title: option.label, count: option.enabledGroupCount, accent: nil, showsHashPrefix: false)
        }
    }

    private func homeSidebarChipSection(
        sectionId: String,
        title: String,
        options: [HomeSidebarChipItem],
        selectedId: String,
        onSelect: @escaping (String) -> Void,
        onMoveTag: ((String, String, HomeTagMovePlacement) -> Void)? = nil,
        onMoveAgent: ((String, String, HomeTagMovePlacement) -> Void)? = nil,
        headerAction: (() -> Void)? = nil,
        headerActionHelp: String? = nil
    ) -> some View {
        let expanded = homeContainer.isHomeSidebarSectionExpanded(sectionId)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    homeContainer.toggleHomeSidebarSection(sectionId)
                } label: {
                    HStack(spacing: 8) {
                        Text(title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                            .lineLimit(1)
                            .textCase(.uppercase)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(expanded ? t("home.sidebar.collapse") : t("home.sidebar.expand")): \(title)")

                if let headerAction {
                    Button(action: headerAction) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(headerActionHelp ?? title)
                }

                Button {
                    homeContainer.toggleHomeSidebarSection(sectionId)
                } label: {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .frame(width: Self.homeSidebarToggleButtonSize, alignment: .center)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(expanded ? t("home.sidebar.collapse") : t("home.sidebar.expand")): \(title)")
            }

            if expanded {
                WrappingHStack(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(options) { option in
                        homeSidebarChip(
                            option: option,
                            isSelected: selectedId == option.id,
                            onMoveTag: onMoveTag,
                            onMoveAgent: onMoveAgent,
                            agentFrames: homeAgentDragFrames,
                            activeAgentID: $activeHomeAgentDragID,
                            activeTargetAgentID: $activeHomeAgentDropTargetID,
                            activePlacement: $activeHomeAgentDropPlacement,
                            activeDragTranslation: $activeHomeAgentDragTranslation
                        ) {
                            onSelect(option.id)
                        }
                    }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 6) {
                        ForEach(options) { option in
                            homeSidebarChip(
                                option: option,
                                isSelected: selectedId == option.id,
                                onMoveTag: onMoveTag,
                                onMoveAgent: onMoveAgent,
                                agentFrames: homeAgentDragFrames,
                                activeAgentID: $activeHomeAgentDragID,
                                activeTargetAgentID: $activeHomeAgentDropTargetID,
                                activePlacement: $activeHomeAgentDropPlacement,
                                activeDragTranslation: $activeHomeAgentDragTranslation
                            ) {
                                onSelect(option.id)
                            }
                        }
                    }
                    .padding(.horizontal, Self.homeSidebarChipBleed)
                }
                .padding(.horizontal, -Self.homeSidebarChipBleed)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .coordinateSpace(name: HomeSidebarAgentDragCoordinateSpace.name)
        .background {
            if onMoveAgent != nil {
                HomeSidebarAgentEventMonitor(
                    frames: homeAgentDragFrames,
                    onDragChanged: { sourceAgentID, location in
                        activeHomeAgentDragID = sourceAgentID
                        updateHomeAgentDragTranslation(sourceAgentID: sourceAgentID, location: location)
                        updateHomeAgentDropTarget(sourceAgentID: sourceAgentID, location: location)
                    },
                    onDragEnded: { sourceAgentID, location in
                        updateHomeAgentDragTranslation(sourceAgentID: sourceAgentID, location: location)
                        updateHomeAgentDropTarget(sourceAgentID: sourceAgentID, location: location)
                        defer {
                            activeHomeAgentDragID = nil
                            activeHomeAgentDropTargetID = nil
                            activeHomeAgentDragTranslation = .zero
                        }
                        guard let targetAgentID = activeHomeAgentDropTargetID,
                              targetAgentID != sourceAgentID else {
                            return
                        }
                        onMoveAgent?(sourceAgentID, targetAgentID, activeHomeAgentDropPlacement)
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onPreferenceChange(HomeSidebarChipFramePreferenceKey.self) { frames in
            guard onMoveAgent != nil else {
                return
            }
            if homeAgentDragFrames != frames {
                homeAgentDragFrames = frames
            }
        }
    }

    private func updateHomeAgentDragTranslation(sourceAgentID: String, location: CGPoint) {
        guard let sourceFrame = homeAgentDragFrames[sourceAgentID] else {
            activeHomeAgentDragTranslation = .zero
            return
        }
        activeHomeAgentDragTranslation = CGSize(
            width: location.x - sourceFrame.midX,
            height: 0
        )
    }

    private func updateHomeAgentDropTarget(sourceAgentID: String, location: CGPoint) {
        let candidate = homeAgentDragFrames
            .filter { id, _ in id != sourceAgentID }
            .min { left, right in
                abs(location.x - left.value.midX) < abs(location.x - right.value.midX)
            }
        guard let candidate else {
            activeHomeAgentDropTargetID = nil
            return
        }
        activeHomeAgentDropTargetID = candidate.key
        activeHomeAgentDropPlacement = location.x < candidate.value.midX ? .before : .after
    }

    private func homeSidebarChip(
        option: HomeSidebarChipItem,
        isSelected: Bool,
        onMoveTag: ((String, String, HomeTagMovePlacement) -> Void)? = nil,
        onMoveAgent: ((String, String, HomeTagMovePlacement) -> Void)? = nil,
        agentFrames: [String: CGRect],
        activeAgentID: Binding<String?>,
        activeTargetAgentID: Binding<String?>,
        activePlacement: Binding<HomeTagMovePlacement>,
        activeDragTranslation: Binding<CGSize>,
        action: @escaping () -> Void
    ) -> some View {
        homeFilterPill(
            title: option.title,
            count: option.count,
            accent: option.accent ?? accent,
            showsHashPrefix: option.showsHashPrefix,
            isSelected: isSelected,
            tagID: option.id == "all" ? nil : option.id,
            onMoveTag: onMoveTag,
            agentID: option.id == "all" ? nil : option.id,
            agentFrames: agentFrames,
            activeAgentID: activeAgentID,
            activeTargetAgentID: activeTargetAgentID,
            activePlacement: activePlacement,
            activeDragTranslation: activeDragTranslation,
            onMoveAgent: onMoveAgent,
            action: action
        )
    }

    private func homeSidebarProjectSection(groupCards: [GroupCardModel]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 2) {
                Text(t("home.sidebar.projects"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .lineLimit(1)
                    .textCase(.uppercase)
                Spacer(minLength: 0)
                Button {
                    projectEditorDraft = ProjectEditorDraft(projectId: nil, title: "", projectPath: "")
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .desktopMotionButton(kind: .icon, theme: theme, accent: accent, isEnabled: true)
                .help(t("project_scope.editor.add_title"))
                .accessibilityLabel(t("project_scope.editor.add_title"))

                homeProjectScopeRefreshButton
            }
            .padding(.trailing, 2)

            homeProjectScopeList(groupCards: groupCards)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func homeProjectScopeList(groupCards: [GroupCardModel]) -> some View {
        let partitions = homeContainer.partitionedRecentProjectScopes()
        let isUnavailableExpanded = homeContainer.isUnavailableProjectsExpanded()
        let hasSelectedUnavailableProject = partitions.unavailable.contains {
            viewModel.selectedProjectScope == .project($0.projectId)
        }

        return VStack(alignment: .leading, spacing: 6) {
            homeProjectScopeRow(
                title: t("project_scope.global"),
                projectPath: nil,
                pathStatus: nil,
                count: groupCards.count,
                isSelected: viewModel.selectedProjectScope == .global
            ) {
                Task {
                    await homeContainer.selectProjectScope(.global)
                }
            }

            ForEach(partitions.available, id: \.projectId) { item in
                homeProjectScopeRow(
                    title: item.title,
                    projectId: item.projectId,
                    projectPath: item.projectPath,
                    pathStatus: item.pathStatus,
                    count: homeContainer.enabledGroupCount(forProjectId: item.projectId),
                    isSelected: viewModel.selectedProjectScope == .project(item.projectId),
                    action: {
                        Task {
                            await homeContainer.selectProjectScope(.project(item.projectId))
                        }
                    },
                    onEdit: {
                        projectEditorDraft = ProjectEditorDraft(
                            projectId: item.projectId,
                            title: item.title,
                            projectPath: item.projectPath ?? ""
                        )
                    },
                    onForget: {
                        projectToForget = item.projectId
                    }
                )
            }

            if !partitions.unavailable.isEmpty {
                homeUnavailableProjectsToggleRow(
                    count: partitions.unavailable.count,
                    isExpanded: isUnavailableExpanded,
                    hasSelectedProject: hasSelectedUnavailableProject
                ) {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        homeContainer.toggleUnavailableProjectsExpanded()
                    }
                }

                if isUnavailableExpanded {
                    ForEach(partitions.unavailable, id: \.projectId) { item in
                        homeProjectScopeRow(
                            title: item.title,
                            projectId: item.projectId,
                            projectPath: item.projectPath,
                            pathStatus: item.pathStatus,
                            count: nil,
                            isSelected: false,
                            action: {},
                            onEdit: {
                                projectEditorDraft = ProjectEditorDraft(
                                    projectId: item.projectId,
                                    title: item.title,
                                    projectPath: item.projectPath ?? ""
                                )
                            },
                            onForget: {
                                projectToForget = item.projectId
                            }
                        )
                    }
                }
            }
        }
    }

    private func homeUnavailableProjectsToggleRow(
        count: Int,
        isExpanded: Bool,
        hasSelectedProject: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let showsSelectedAccent = !isExpanded && hasSelectedProject
        return Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .frame(width: 12, alignment: .center)

                Text(t("project_scope.unavailable_section"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .lineLimit(1)

                Spacer(minLength: 0)

                Text("\(count)")
                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .lineLimit(1)
                    .padding(.trailing, 6)
                    .frame(minWidth: 24, minHeight: 20, alignment: .trailing)
            }
            .padding(.leading, 10)
            .padding(.trailing, 2)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Self.projectScopePillBackground(
                    isSelected: showsSelectedAccent,
                    accent: accent,
                    theme: theme
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .stroke(
                        showsSelectedAccent ? AppTheme.brand(for: accent, in: theme).opacity(0.35) : Color.clear,
                        lineWidth: 0.5
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(isExpanded ? t("home.sidebar.collapse") : t("home.sidebar.expand")): \(t("project_scope.unavailable_section")) (\(count))"
        )
    }

    private var homeProjectScopeRefreshButton: some View {
        HomeProjectScopeRefreshButtonView(
            viewModel: viewModel,
            theme: theme,
            accent: accent,
            onRefresh: {
                await homeContainer.refreshProjectScopes()
            }
        )
    }

    private func homeProjectScopeRow(
        title: String,
        projectId: String? = nil,
        projectPath: String?,
        pathStatus: String?,
        count: Int?,
        isSelected: Bool,
        action: @escaping () -> Void,
        onEdit: (() -> Void)? = nil,
        onForget: (() -> Void)? = nil
    ) -> some View {
        let isUnavailable = projectId != nil && pathStatus != nil && pathStatus != "usable"
        let hasDriftWarning = projectId.flatMap { id -> Bool? in
            guard !isUnavailable,
                  let summary = viewModel.projectScopeStatusByProjectId[id] else { return nil }
            return summary.excludeStatus == "drifted"
        } ?? false

        return HomeProjectScopeRowView(
            title: title,
            projectId: projectId,
            projectPath: projectPath,
            isUnavailable: isUnavailable,
            hasDriftWarning: hasDriftWarning,
            count: count,
            isSelected: isSelected,
            theme: theme,
            accent: accent,
            locale: locale,
            action: action,
            onEdit: onEdit,
            onReveal: projectPath.map { path in { openPath(path) } },
            onForget: onForget
        )
    }

    private func homeFilterPill(
        title: String,
        count: Int? = nil,
        accent: DesktopAccentColor,
        showsHashPrefix: Bool = false,
        isSelected: Bool,
        tagID: String? = nil,
        onMoveTag: ((String, String, HomeTagMovePlacement) -> Void)? = nil,
        agentID: String? = nil,
        agentFrames: [String: CGRect] = [:],
        activeAgentID: Binding<String?> = .constant(nil),
        activeTargetAgentID: Binding<String?> = .constant(nil),
        activePlacement: Binding<HomeTagMovePlacement> = .constant(.before),
        activeDragTranslation: Binding<CGSize> = .constant(.zero),
        onMoveAgent: ((String, String, HomeTagMovePlacement) -> Void)? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(HomeSidebarChipTitleFormatter.displayTitle(title, showsHashPrefix: showsHashPrefix))
                    .font(.system(size: 12, weight: .regular))

                if let count {
                    Text("\(count)")
                        .font(.system(size: 10, weight: .regular))
                        .opacity(0.78)
                }
            }
                .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                .padding(.horizontal, 10)
                .frame(height: Self.homeFilterPillHeight)
                .frame(maxWidth: .infinity)
                .background(
                    AppTheme.brand(for: accent, in: theme).opacity(
                        isSelected
                            ? (theme == .dark ? 0.28 : 0.18)
                            : (theme == .dark ? 0.22 : 0.14)
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: Self.homeFilterPillCornerRadius))
                .overlay {
                    RoundedRectangle(cornerRadius: Self.homeFilterPillCornerRadius)
                        .stroke(
                            isSelected ? AppTheme.brand(for: accent, in: theme).opacity(0.35) : Color.clear,
                            lineWidth: 0.5
                        )
                }
        }
        .buttonStyle(.plain)
        .opacity(isSelected ? 1.0 : 0.58)
        .modifier(
            HomeSidebarAgentReorderModifier(
                agentID: agentID,
                activeAgentID: activeAgentID,
                activeTargetAgentID: activeTargetAgentID,
                activePlacement: activePlacement,
                activeDragTranslation: activeDragTranslation,
                onMoveAgent: onMoveAgent
            )
        )
        .modifier(HomeSidebarTagReorderModifier(tagID: tagID, onMoveTag: onMoveTag))
    }

    static func projectScopePillBackground(
        isSelected: Bool,
        accent: DesktopAccentColor,
        theme: DesktopThemeMode
    ) -> Color {
        guard isSelected else {
            return AppTheme.scopePillBackground(isSelected: false, for: theme)
        }
        return AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.28 : 0.18)
    }

    static func projectScopePillOpacityLabel(
        isSelected: Bool,
        theme: DesktopThemeMode
    ) -> String? {
        guard isSelected else {
            return nil
        }
        return theme == .dark ? "alpha 28%" : "alpha 18%"
    }

    private func t(_ key: String, _ arguments: CVarArg...) -> String {
        L10n.string(key, locale: locale, arguments: arguments)
    }

    @ViewBuilder
    private func actionIcon(_ icon: ActionIcon, size: CGFloat, foreground: NSColor? = nil) -> some View {
        if let foreground, let image = icon.symbolImage(size: size, foreground: foreground) {
            Image(nsImage: image)
                .renderingMode(.original)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
        } else if let image = icon.image(size: size) {
            Image(nsImage: image)
                .renderingMode(.template)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            Color.clear.frame(width: size, height: size)
        }
    }

    private func toolbarIconButton(
        _ icon: ActionIcon,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            actionIcon(icon, size: 14)
                .foregroundStyle(AppTheme.textPrimary(for: theme))
                .frame(width: Self.toolbarButtonSize, height: Self.toolbarButtonSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .desktopMotionButton(kind: .icon, theme: theme, accent: accent, isEnabled: true)
        .frame(width: Self.toolbarButtonSize, height: Self.toolbarButtonSize)
        .contentShape(Rectangle())
        .background(AppTheme.headerControlFill(for: theme))
        .shadow(color: AppTheme.controlShadow(for: theme), radius: 4, x: 0, y: 2)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
        .accessibilityLabel(toolbarIconLabel(icon))
    }

    private func toolbarIconLabel(_ icon: ActionIcon) -> String {
        switch icon {
        case .back:
            return t("common.action.back")
        case .groupEditor:
            return t("group_editor.title")
        case .import:
            return t("page.import.title")
        case .settings:
            return t("page.settings.title")
        case .update:
            return t("common.action.refresh")
        case .usage:
            return t("page.usage.title")
        default:
            return icon.rawValue
        }
    }

    @ViewBuilder
    private func searchClearButton(
        isVisible: Bool,
        action: @escaping () -> Void
    ) -> some View {
        if isVisible {
            Button(action: action) {
                actionIcon(.close, size: 14)
                    .foregroundStyle(AppTheme.statusError(for: theme))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(t("search.action.clear"))
            .accessibilityLabel(t("search.action.clear"))
        }
    }
}

extension MainView {
    nonisolated static let toolbarButtonSize: CGFloat = 34
    nonisolated static let headerLeadingWidth: CGFloat = 220
    nonisolated static let nonHomeHeaderLeadingPadding: CGFloat = homeSidebarTrafficLightLeadingInset + homeCollapsedHeaderButtonGap
    nonisolated static let nonHomeHeaderTrailingPadding: CGFloat = homeMainHeaderSidePadding
    nonisolated static let importHeaderMinimumSearchFieldWidth: CGFloat = 196
    nonisolated static let importHeaderHorizontalPadding: CGFloat = nonHomeHeaderLeadingPadding + nonHomeHeaderTrailingPadding
    nonisolated static let importHeaderRegularItemSpacing: CGFloat = 8
    nonisolated static let importHeaderCompactItemSpacing: CGFloat = 6
    nonisolated static let importHeaderCompactLeadingWidth: CGFloat = 84
    private static let importHeaderModeButtonHorizontalPadding: CGFloat = 22
    private static let importHeaderModeButtonWidthAllowance: CGFloat = 8
    private static let importHeaderModeButtonIconAllowance: CGFloat = 12
    nonisolated static let homeSidebarRegularWidth: CGFloat = 244
    nonisolated static let homeSidebarNarrowWidth: CGFloat = 208
    nonisolated static let homeSidebarTrafficLightLeadingInset: CGFloat = 68
    nonisolated static let homeSidebarToggleButtonSize: CGFloat = 28
    nonisolated static let homeSidebarHeaderHeight: CGFloat = 52
    nonisolated static let homeSidebarHorizontalPadding: CGFloat = 12
    static let homeSidebarChipBleed: CGFloat = 12
    static let homeTitlebarControlTopPadding: CGFloat = 8
    nonisolated static let homeMainHeaderBrandWidth: CGFloat = 132
    nonisolated static let homeMainHeaderSidePadding: CGFloat = 16
    nonisolated static let homeMainHeaderHorizontalPadding: CGFloat = homeMainHeaderSidePadding * 2
    nonisolated static let homeCollapsedHeaderButtonGap: CGFloat = 12
    nonisolated static let homeCollapsedHeaderLeadingPadding: CGFloat = homeSidebarTrafficLightLeadingInset + homeCollapsedHeaderButtonGap
    nonisolated static let homeMainHeaderItemSpacing: CGFloat = 12
    nonisolated static let homeMainHeaderCollapsedItemSpacing: CGFloat = 8
    nonisolated static let homeMainHeaderMinimumSearchFieldWidth: CGFloat = 160
    nonisolated static let homeGridHorizontalPadding: CGFloat = 32
    static let homeProjectPillHeight: CGFloat = 28
    static let homeFilterPillHeight: CGFloat = 28
    static let homeProjectScopeRefreshButtonSize: CGFloat = 24
    static let homeProjectPillCornerRadius: CGFloat = 8
    static let homeFilterPillCornerRadius: CGFloat = 8
    static let homeLeadingFixedButtonsAreCentered = true
    private static let homeLeadingButtonHorizontalPadding: CGFloat = 20
    private static let homeLeadingProjectIndicatorAllowance: CGFloat = 12

    static func homeGroupCardDisplayMode(for density: DesktopCardDensity) -> GroupCardDisplayMode {
        switch density {
        case .comfortable:
            return .homeComfortable
        case .compact:
            return .homeCompact
        }
    }

    static func menuGroupCardDisplayMode(for density: DesktopCardDensity) -> GroupCardDisplayMode {
        switch density {
        case .comfortable:
            return .menuComfortable
        case .compact:
            return .menuCompact
        }
    }

    static func projectScopeShowsSelectionIndicator(isSelected: Bool) -> Bool {
        isSelected
    }

    static func homeLeadingFixedButtonWidth(for locale: Locale) -> CGFloat {
        let projectTitle = L10n.string("project_scope.global", locale: locale)
        let filterTitle = "#\(L10n.string("group_tag.filter.all", locale: locale))"
        let agentTitle = L10n.string("home.sidebar.all_agents", locale: locale)
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let projectWidth = ceil((projectTitle as NSString).size(withAttributes: [.font: font]).width)
        let filterWidth = ceil((filterTitle as NSString).size(withAttributes: [.font: font]).width)
        let agentWidth = ceil((agentTitle as NSString).size(withAttributes: [.font: font]).width)
        let contentWidth = max(projectWidth + homeLeadingProjectIndicatorAllowance, max(filterWidth, agentWidth))
        return contentWidth + homeLeadingButtonHorizontalPadding
    }

    nonisolated static func importHeaderItemSpacing(forWindowWidth width: CGFloat) -> CGFloat {
        width <= 860 ? importHeaderCompactItemSpacing : importHeaderRegularItemSpacing
    }

    nonisolated static func importHeaderLeadingWidth(forWindowWidth width: CGFloat) -> CGFloat {
        width <= 860 ? importHeaderCompactLeadingWidth : headerLeadingWidth
    }

    static func importHeaderModeAndActionButtonWidth(for locale: Locale) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 12, weight: .medium)
        let titles = [
            L10n.string("import.mode.recommended", locale: locale),
            L10n.string("import.mode.local_scan", locale: locale),
            L10n.string("import.mode.local_import", locale: locale),
        ]
        return titles.reduce(CGFloat(0)) { total, title in
            total
                + ceil((title as NSString).size(withAttributes: [.font: font]).width)
                + importHeaderModeButtonHorizontalPadding
                + importHeaderModeButtonWidthAllowance
                + importHeaderModeButtonIconAllowance
        }
    }

    static func fixedImportHeaderControlsWidth(
        forWindowWidth width: CGFloat,
        locale: Locale,
        includesSearchAction: Bool = false
    ) -> CGFloat {
        let spacing = importHeaderItemSpacing(forWindowWidth: width)
        let searchActionWidth = includesSearchAction ? headerSearchActionButtonSize : 0
        let spacingCount: CGFloat = includesSearchAction ? 8 : 7
        return importHeaderLeadingWidth(forWindowWidth: width)
            + searchActionWidth
            + (toolbarButtonSize * 2)
            + importHeaderModeAndActionButtonWidth(for: locale)
            + importHeaderHorizontalPadding
            + (spacing * spacingCount)
    }

    static func importHeaderSearchWidth(
        forWindowWidth width: CGFloat,
        locale: Locale,
        includesSearchAction: Bool = false
    ) -> CGFloat {
        let availableWidth = width - fixedImportHeaderControlsWidth(
            forWindowWidth: width,
            locale: locale,
            includesSearchAction: includesSearchAction
        )
        if availableWidth >= importHeaderMinimumSearchFieldWidth {
            return min(headerSearchFieldWidth, availableWidth)
        }
        return max(0, availableWidth)
    }

    nonisolated static func homeMainColumnWidth(forWindowWidth width: CGFloat, isSidebarVisible: Bool) -> CGFloat {
        let sidebarWidth = isSidebarVisible
            ? (width <= 760 ? homeSidebarNarrowWidth : homeSidebarRegularWidth)
            : 0
        return max(0, width - sidebarWidth)
    }

    nonisolated static let homeMainHeaderGroupingSwitchWidth: CGFloat = 148

    nonisolated static func fixedHomeMainHeaderControlsWidth(
        reservedHorizontalPadding: CGFloat,
        includesSidebarToggle: Bool,
        includesUpdateIndicator: Bool = false,
        includesGroupingSwitch: Bool = false
    ) -> CGFloat {
        let toggleWidth = includesSidebarToggle ? homeSidebarToggleButtonSize : 0
        let groupingSwitchWidth = includesGroupingSwitch ? homeMainHeaderGroupingSwitchWidth : 0
        let buttonCount: CGFloat = includesUpdateIndicator ? 6 : 5
        let spacingCount: CGFloat = (includesSidebarToggle ? 8 : 7)
            + (includesUpdateIndicator ? 1 : 0)
            + (includesGroupingSwitch ? 1 : 0)
        let itemSpacing = homeMainHeaderItemSpacing(includesSidebarToggle: includesSidebarToggle)
        return (toolbarButtonSize * buttonCount)
            + toggleWidth
            + groupingSwitchWidth
            + homeMainHeaderBrandWidth
            + reservedHorizontalPadding
            + (itemSpacing * spacingCount)
    }

    nonisolated static func homeMainHeaderItemSpacing(includesSidebarToggle: Bool) -> CGFloat {
        includesSidebarToggle ? homeMainHeaderCollapsedItemSpacing : homeMainHeaderItemSpacing
    }

    nonisolated static func homeMainHeaderSearchWidth(
        forMainColumnWidth mainColumnWidth: CGFloat,
        reservedHorizontalPadding: CGFloat,
        includesSidebarToggle: Bool,
        includesUpdateIndicator: Bool = false,
        includesGroupingSwitch: Bool = false
    ) -> CGFloat {
        let fixedControlsWidth = fixedHomeMainHeaderControlsWidth(
            reservedHorizontalPadding: reservedHorizontalPadding,
            includesSidebarToggle: includesSidebarToggle,
            includesUpdateIndicator: includesUpdateIndicator,
            includesGroupingSwitch: includesGroupingSwitch
        )
        let availableWidth = mainColumnWidth - fixedControlsWidth
        if availableWidth >= homeMainHeaderMinimumSearchFieldWidth {
            return min(headerSearchFieldWidth, availableWidth)
        }
        return max(0, availableWidth)
    }

    nonisolated static func homeMainHeaderSearchWidth(forMainColumnWidth mainColumnWidth: CGFloat) -> CGFloat {
        homeMainHeaderSearchWidth(
            forMainColumnWidth: mainColumnWidth,
            reservedHorizontalPadding: homeMainHeaderHorizontalPadding,
            includesSidebarToggle: false
        )
    }

    nonisolated static func homeGridAvailableWidth(
        forWindowWidth width: CGFloat,
        isSidebarVisible: Bool
    ) -> CGFloat {
        let sidebarWidth = isSidebarVisible
            ? (width <= 760 ? homeSidebarNarrowWidth : homeSidebarRegularWidth)
            : 0
        return max(0, width - sidebarWidth - homeGridHorizontalPadding)
    }

    nonisolated static func homeGridColumnCount(
        forWindowWidth width: CGFloat,
        isSidebarVisible: Bool
    ) -> Int {
        let availableWidth = homeGridAvailableWidth(
            forWindowWidth: width,
            isSidebarVisible: isSidebarVisible
        )
        let columns = Int((availableWidth + 14) / (304 + 14))
        return min(4, max(1, columns))
    }

    nonisolated static func homeGridFrameWidth(
        forWindowWidth width: CGFloat,
        isSidebarVisible: Bool
    ) -> CGFloat {
        let availableWidth = homeGridAvailableWidth(
            forWindowWidth: width,
            isSidebarVisible: isSidebarVisible
        )
        let columnCount = homeGridColumnCount(
            forWindowWidth: width,
            isSidebarVisible: isSidebarVisible
        )
        let columns = CGFloat(columnCount)
        let spacing = CGFloat(max(columnCount - 1, 0)) * 14
        let gridWidth = 304 * columns + spacing
        return availableWidth > 0 ? min(availableWidth, gridWidth) : gridWidth
    }

}

private struct MainToastOverlayView: View {
    let viewModel: MainViewModel
    let theme: DesktopThemeMode

    var body: some View {
        Group {
            if let toast = viewModel.toast {
                MainToastBannerView(toast: toast, theme: theme)
                    .padding(.top, 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture {
                        viewModel.dismissToast()
                    }
            }
        }
        .task(id: viewModel.toast?.id) {
            guard let toast = viewModel.toast, toast.style != .loading else { return }
            let toastId = toast.id
            try? await Task.sleep(for: .seconds(2))
            viewModel.dismissToast(id: toastId)
        }
    }
}

private struct MainToastBannerView: View {
    let toast: ToastState
    let theme: DesktopThemeMode

    var body: some View {
        HStack(spacing: 10) {
            if toast.style == .loading {
                ProgressView()
                    .controlSize(.small)
            }
            Text(toast.message)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(toastBackground(toast.style))
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .stroke(toastBorder(toast.style), lineWidth: 1)
        )
        .foregroundStyle(toastForeground(toast.style))
    }

    private func toastBackground(_ style: ToastStyle) -> Color {
        switch style {
        case .loading:
            return AppTheme.surface(for: theme)
        case .success:
            return theme == .dark
                ? Color(red: 20.0 / 255.0, green: 83.0 / 255.0, blue: 45.0 / 255.0)
                : Color(red: 220.0 / 255.0, green: 252.0 / 255.0, blue: 231.0 / 255.0)
        case .neutral:
            return AppTheme.surface(for: theme)
        case .error:
            return theme == .dark
                ? Color(red: 127.0 / 255.0, green: 29.0 / 255.0, blue: 29.0 / 255.0)
                : Color(red: 254.0 / 255.0, green: 242.0 / 255.0, blue: 242.0 / 255.0)
        }
    }

    private func toastBorder(_ style: ToastStyle) -> Color {
        switch style {
        case .loading:
            return AppTheme.border(for: theme).opacity(theme == .dark ? 0.55 : 0.45)
        case .success:
            return theme == .dark
                ? Color(red: 74.0 / 255.0, green: 222.0 / 255.0, blue: 128.0 / 255.0).opacity(0.26)
                : Color(red: 34.0 / 255.0, green: 197.0 / 255.0, blue: 94.0 / 255.0).opacity(0.18)
        case .neutral:
            return AppTheme.border(for: theme).opacity(theme == .dark ? 0.48 : 0.38)
        case .error:
            return theme == .dark
                ? Color(red: 252.0 / 255.0, green: 165.0 / 255.0, blue: 165.0 / 255.0).opacity(0.24)
                : Color(red: 239.0 / 255.0, green: 68.0 / 255.0, blue: 68.0 / 255.0).opacity(0.16)
        }
    }

    private func toastForeground(_ style: ToastStyle) -> Color {
        switch style {
        case .success:
            return theme == .dark
                ? Color(red: 220.0 / 255.0, green: 252.0 / 255.0, blue: 231.0 / 255.0)
                : Color(red: 22.0 / 255.0, green: 101.0 / 255.0, blue: 52.0 / 255.0)
        case .loading, .neutral, .error:
            return AppTheme.textPrimary(for: theme)
        }
    }
}

private struct HomeProjectScopeRowView: View {
    let title: String
    let projectId: String?
    let projectPath: String?
    let isUnavailable: Bool
    let hasDriftWarning: Bool
    let count: Int?
    let isSelected: Bool
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let locale: Locale
    let action: () -> Void
    let onEdit: (() -> Void)?
    let onReveal: (() -> Void)?
    let onForget: (() -> Void)?

    @State private var isHovered = false

    private func t(_ key: String) -> String {
        L10n.string(key, locale: locale)
    }

    private var showsHoverMenu: Bool {
        projectId != nil && (isUnavailable || isHovered)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            Button {
                guard !isUnavailable else { return }
                action()
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(
                            isUnavailable
                                ? AppTheme.textMuted(for: theme)
                                : AppTheme.textPrimary(for: theme)
                        )
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if let projectPath {
                        Text(projectPath)
                            .font(.system(size: 10, weight: .regular))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if isUnavailable {
                        Text(t("project_scope.unavailable"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isUnavailable)
            .frame(maxWidth: .infinity, alignment: .leading)

            if hasDriftWarning {
                Circle()
                    .fill(AppTheme.statusWarning(for: theme))
                    .frame(width: 6, height: 6)
                    .help(t("project_scope.bar.badge.needs_sync"))
            }

            trailingSlot
        }
        .padding(.leading, 10)
        .padding(.trailing, 2)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(isUnavailable ? 0.62 : 1.0)
        .desktopMotionChip(
            kind: .pill,
            theme: theme,
            accent: accent,
            isEnabled: !isUnavailable,
            isSelected: isSelected && !isUnavailable
        )
        .background(
            MainView.projectScopePillBackground(
                isSelected: isSelected && !isUnavailable,
                accent: accent,
                theme: theme
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay {
            RoundedRectangle(cornerRadius: 7)
                .stroke(
                    isSelected && !isUnavailable ? AppTheme.brand(for: accent, in: theme).opacity(0.35) : Color.clear,
                    lineWidth: 0.5
                )
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .contextMenu {
            if let onEdit {
                Button(t("project_scope.menu.edit"), action: onEdit)
            }
            if let onReveal, !isUnavailable {
                Button(t("project_scope.menu.reveal"), action: onReveal)
            }
            if projectId != nil, let onForget {
                Button(t("project_scope.forget"), role: .destructive, action: onForget)
            }
        }
    }

    @ViewBuilder
    private var trailingSlot: some View {
        ZStack(alignment: .trailing) {
            if let count {
                Text("\(count)")
                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .lineLimit(1)
                    .padding(.trailing, 6)
                    .frame(minWidth: 24, minHeight: 24, alignment: .trailing)
                    .opacity(showsHoverMenu ? 0 : 1)
                    .allowsHitTesting(false)
            }

            if projectId != nil {
                Menu {
                    if let onEdit {
                        Button {
                            onEdit()
                        } label: {
                            Label(t("project_scope.menu.edit"), systemImage: "pencil")
                        }
                    }
                    if let onReveal {
                        Button {
                            onReveal()
                        } label: {
                            Label(t("project_scope.menu.reveal"), systemImage: "arrow.up.forward.square")
                        }
                        .disabled(isUnavailable)
                    }
                    if let onForget {
                        Divider()
                        Button(role: .destructive) {
                            onForget()
                        } label: {
                            Label(t("project_scope.forget"), systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(
                            isHovered
                                ? AppTheme.textPrimary(for: theme)
                                : AppTheme.textMuted(for: theme)
                        )
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .tint(AppTheme.textMuted(for: theme))
                .frame(width: 24, height: 24)
                .opacity(showsHoverMenu ? 1 : 0)
                .allowsHitTesting(showsHoverMenu)
                .help(t("project_scope.menu.more"))
                .accessibilityLabel(t("project_scope.menu.more"))
            }
        }
        .frame(minWidth: 24, minHeight: 24, alignment: .trailing)
    }
}

private struct HomeProjectScopeRefreshButtonView: View {
    let viewModel: MainViewModel
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let onRefresh: () async -> Void

    @State private var rotation: Double = 0

    var body: some View {
        let isRefreshing = viewModel.isRefreshing
        Button {
            Task {
                await onRefresh()
            }
        } label: {
            Group {
                if let image = ActionIcon.update.image(size: 12) {
                    Image(nsImage: image)
                        .renderingMode(.template)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 12, height: 12)
                } else {
                    Color.clear.frame(width: 12, height: 12)
                }
            }
            .foregroundStyle(AppTheme.textMuted(for: theme))
            .rotationEffect(.degrees(rotation))
            .frame(width: MainView.homeProjectScopeRefreshButtonSize, height: MainView.homeProjectScopeRefreshButtonSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .desktopMotionButton(kind: .icon, theme: theme, accent: accent, isEnabled: !isRefreshing)
        .disabled(isRefreshing)
        .opacity(isRefreshing ? 0.62 : 1.0)
        .background(
            isRefreshing
                ? AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.24 : 0.18)
                : Color.clear
        )
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .stroke(
                    isRefreshing ? AppTheme.brand(for: accent, in: theme).opacity(0.35) : Color.clear,
                    lineWidth: 0.5
                )
        }
        .onChange(of: isRefreshing) { _, refreshing in
            if refreshing {
                withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                    rotation = 360
                }
            } else {
                withAnimation(.easeInOut(duration: 0.28)) {
                    rotation = 0
                }
            }
        }
    }
}

private struct ImportSearchPromptRotatorView: View {
    let importScreenState: ImportScreenState
    let locale: Locale
    let accent: DesktopAccentColor
    let theme: DesktopThemeMode

    private var prompts: [MainView.ImportSearchPrompt] {
        MainView.importSearchPrompts(locale: locale)
    }

    private var activePrompt: MainView.ImportSearchPrompt {
        guard !prompts.isEmpty else {
            return MainView.ImportSearchPrompt(leadingText: "", fixedText: "", trailingText: "")
        }
        return prompts[importScreenState.placeholderIndex % prompts.count]
    }

    var body: some View {
        let prompt = activePrompt
        HStack(spacing: 0) {
            ZStack {
                Text(prompt.leadingText)
                    .id("leading-\(prompt.id)")
                    .transition(.asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .opacity),
                        removal: .move(edge: .top).combined(with: .opacity)
                    ))
            }
            .foregroundStyle(AppTheme.importSearchPromptText(for: accent, in: theme))
            .frame(width: MainView.importPromptLeadingWidth(for: locale), alignment: .center)
            Text(prompt.fixedText)
                .foregroundStyle(AppTheme.importSearchPromptFixedText(for: theme))
            ZStack {
                Text(prompt.trailingText)
                    .id("trailing-\(prompt.id)")
                    .transition(.asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .opacity),
                        removal: .move(edge: .top).combined(with: .opacity)
                    ))
            }
            .foregroundStyle(AppTheme.importSearchPromptText(for: accent, in: theme))
            .frame(width: MainView.importPromptTrailingWidth(for: locale), alignment: .center)
        }
        .task(id: locale.identifier) {
            let count = prompts.count
            guard count > 1 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2.2))
                guard !Task.isCancelled else { break }
                await MainActor.run {
                    withAnimation(.easeInOut(duration: 0.28)) {
                        importScreenState.placeholderIndex = (importScreenState.placeholderIndex + 1) % count
                    }
                }
            }
        }
    }
}

private struct LayoutMetrics {
    let width: CGFloat

    var isNarrowTopBar: Bool {
        width <= 860
    }

    var gridColumnCount: Int {
        let availableWidth = max(0, width - 32)
        let columns = Int((availableWidth + 14) / (304 + 14))
        return min(4, max(1, columns))
    }

    var detailStacks: Bool {
        width <= 620
    }

    var detailSidebarWidth: CGFloat {
        detailStacks ? max(0, width - 24) : (width <= 860 ? 230 : 280)
    }

    var gridFrameWidth: CGFloat {
        let availableWidth = max(0, width - 32)
        let columns = CGFloat(gridColumnCount)
        let spacing = CGFloat(max(gridColumnCount - 1, 0)) * 14
        let gridWidth = 304 * columns + spacing
        return availableWidth > 0 ? min(availableWidth, gridWidth) : gridWidth
    }

    var homeSidebarWidth: CGFloat {
        width <= 760 ? MainView.homeSidebarNarrowWidth : MainView.homeSidebarRegularWidth
    }

}

private struct RenameSourceDialog: View {
    @Binding var draft: String
    let title: String
    let saveTitle: String
    let cancelTitle: String
    let placeholder: String
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let onCancel: () -> Void
    let onSave: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
                .lineLimit(1)

            TextField(placeholder, text: $draft)
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
                .accessibilityLabel(title)
                .padding(.horizontal, 10)
                .frame(height: 34)
                .background(AppTheme.headerControlFill(for: theme))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                }
                .onSubmit(onSave)

            HStack(spacing: 8) {
                Spacer(minLength: 0)

                Button(cancelTitle, action: onCancel)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(AppTheme.toolbarButtonBackground(for: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                Button(saveTitle, action: onSave)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.pageBackground(for: theme))
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(AppTheme.brand(for: accent, in: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(16)
        .background(AppTheme.surface(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }
}

struct EmptyStateChrome: ViewModifier {
    let theme: DesktopThemeMode
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content
                .background(AppTheme.toolbarButtonBackground(for: theme))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .shadow(color: AppTheme.softShadow(for: theme), radius: 10, x: 0, y: 6)
        } else {
            content
        }
    }
}

enum DesktopThemeMode: String {
    case light
    case dark
}

enum DesktopAccentColor: String, CaseIterable, Identifiable {
    case blue
    case green
    case yellow
    case pink
    case orange
    case purple

    var id: String { rawValue }

    var title: String {
        switch self {
        case .blue:
            return "Blue"
        case .green:
            return "Green"
        case .yellow:
            return "Yellow"
        case .pink:
            return "Pink"
        case .orange:
            return "Orange"
        case .purple:
            return "Purple"
        }
    }
}

enum AppTheme {
    static func brand(for accent: DesktopAccentColor) -> Color {
        brand(for: accent, in: .light)
    }

    static func brand(for accent: DesktopAccentColor, in mode: DesktopThemeMode) -> Color {
        switch (accent, mode) {
        case (.blue, .light):
            return Color(red: 59.0 / 255.0, green: 130.0 / 255.0, blue: 246.0 / 255.0)
        case (.blue, .dark):
            return Color(red: 125.0 / 255.0, green: 176.0 / 255.0, blue: 255.0 / 255.0)
        case (.green, .light):
            return Color(red: 34.0 / 255.0, green: 197.0 / 255.0, blue: 94.0 / 255.0)
        case (.green, .dark):
            return Color(red: 74.0 / 255.0, green: 222.0 / 255.0, blue: 128.0 / 255.0)
        case (.yellow, .light):
            return Color(red: 234.0 / 255.0, green: 179.0 / 255.0, blue: 8.0 / 255.0)
        case (.yellow, .dark):
            return Color(red: 250.0 / 255.0, green: 204.0 / 255.0, blue: 21.0 / 255.0)
        case (.pink, .light):
            return Color(red: 236.0 / 255.0, green: 72.0 / 255.0, blue: 153.0 / 255.0)
        case (.pink, .dark):
            return Color(red: 244.0 / 255.0, green: 114.0 / 255.0, blue: 182.0 / 255.0)
        case (.orange, .light):
            return Color(red: 249.0 / 255.0, green: 115.0 / 255.0, blue: 22.0 / 255.0)
        case (.orange, .dark):
            return Color(red: 251.0 / 255.0, green: 146.0 / 255.0, blue: 60.0 / 255.0)
        case (.purple, .light):
            return Color(red: 139.0 / 255.0, green: 92.0 / 255.0, blue: 246.0 / 255.0)
        case (.purple, .dark):
            return Color(red: 167.0 / 255.0, green: 139.0 / 255.0, blue: 250.0 / 255.0)
        }
    }

    static func importSearchPromptText(for accent: DesktopAccentColor, in mode: DesktopThemeMode) -> Color {
        brand(for: accent, in: mode).opacity(mode == .dark ? 0.5576 : 0.4836)
    }

    static func importSearchPromptFixedText(for mode: DesktopThemeMode) -> Color {
        textMuted(for: mode).opacity(mode == .dark ? 0.82 : 0.78)
    }

    struct ControlSize {
        let width: CGFloat
        let height: CGFloat
        let cornerRadius: CGFloat
        let fontSize: CGFloat

        static let desktop = ControlSize(width: 30, height: 30, cornerRadius: 8, fontSize: 10)
        static let desktopWide = ControlSize(width: 42, height: 34, cornerRadius: 8, fontSize: 10)
        static let compact = ControlSize(width: 20, height: 19, cornerRadius: 6, fontSize: 7)
        static let chip = ControlSize(width: 0, height: 34, cornerRadius: 8, fontSize: 11)
        static let menuChip = ControlSize(width: 0, height: 19, cornerRadius: 6, fontSize: 8)
        static let status = ControlSize(width: 0, height: 22, cornerRadius: 8, fontSize: 9)
    }

    static func pageBackground(for mode: DesktopThemeMode) -> Color {
        neutralCardColor(.color3, for: mode)
    }

    static func surface(for mode: DesktopThemeMode) -> Color {
        neutralCardColor(.color1, for: mode)
    }

    static func groupCardFill(for mode: DesktopThemeMode) -> Color {
        neutralCardColor(.color1, for: mode)
    }

    static func headerBackground(for mode: DesktopThemeMode) -> Color {
        neutralCardColor(.color3, for: mode)
    }

    static func detailHeaderBackground(for mode: DesktopThemeMode) -> Color {
        neutralCardColor(.color1, for: mode)
    }

    static func detailBodyBackground(for mode: DesktopThemeMode) -> Color {
        neutralCardColor(.color2, for: mode)
    }

    static func detailHeaderBottomBorder(for mode: DesktopThemeMode) -> Color {
        neutralCardColor(.color3, for: mode).opacity(0.5)
    }

    static func headerControlFill(for mode: DesktopThemeMode) -> Color {
        neutralCardColor(.color1, for: mode)
    }

    static func toolbarButtonBackground(for mode: DesktopThemeMode) -> Color {
        switch mode {
        case .light:
            return Color.white.opacity(0.55)
        case .dark:
            return Color.white.opacity(0.10)
        }
    }

    static func toolbarGlass(for mode: DesktopThemeMode) -> Color {
        switch mode {
        case .light:
            return Color.white.opacity(0.44)
        case .dark:
            return Color.white.opacity(0.08)
        }
    }

    static func textPrimary(for mode: DesktopThemeMode) -> Color {
        switch mode {
        case .light:
            return Color(red: 38.0 / 255.0, green: 38.0 / 255.0, blue: 38.0 / 255.0)
        case .dark:
            return Color(red: 239.0 / 255.0, green: 239.0 / 255.0, blue: 241.0 / 255.0)
        }
    }

    static func textMuted(for mode: DesktopThemeMode) -> Color {
        switch mode {
        case .light:
            return Color(red: 38.0 / 255.0, green: 38.0 / 255.0, blue: 38.0 / 255.0).opacity(0.62)
        case .dark:
            return Color(red: 229.0 / 255.0, green: 229.0 / 255.0, blue: 231.0 / 255.0).opacity(0.68)
        }
    }

    static func textMutedNSColor(for mode: DesktopThemeMode) -> NSColor {
        switch mode {
        case .light:
            return NSColor(
                calibratedRed: 38.0 / 255.0,
                green: 38.0 / 255.0,
                blue: 38.0 / 255.0,
                alpha: 0.62
            )
        case .dark:
            return NSColor(
                calibratedRed: 229.0 / 255.0,
                green: 229.0 / 255.0,
                blue: 231.0 / 255.0,
                alpha: 0.68
            )
        }
    }

    static func searchPlaceholder(for mode: DesktopThemeMode) -> Color {
        switch mode {
        case .light:
            return textMuted(for: mode)
        case .dark:
            return Color(red: 229.0 / 255.0, green: 229.0 / 255.0, blue: 231.0 / 255.0).opacity(0.88)
        }
    }

    static func statusSuccess(for mode: DesktopThemeMode) -> Color {
        switch mode {
        case .light:
            return brand(for: .green, in: .light)
        case .dark:
            return brand(for: .green, in: .dark)
        }
    }

    static func statusWarning(for mode: DesktopThemeMode) -> Color {
        switch mode {
        case .light:
            return brand(for: .yellow, in: .light)
        case .dark:
            return brand(for: .yellow, in: .dark)
        }
    }

    static func statusError(for mode: DesktopThemeMode) -> Color {
        switch mode {
        case .light:
            return brand(for: .orange, in: .light)
        case .dark:
            return Color(red: 252.0 / 255.0, green: 165.0 / 255.0, blue: 165.0 / 255.0)
        }
    }

    static func border(for mode: DesktopThemeMode) -> Color {
        switch mode {
        case .light:
            return Color.black.opacity(0.12)
        case .dark:
            return Color.white.opacity(0.12)
        }
    }

    static func idleChipFill(for mode: DesktopThemeMode) -> Color {
        switch mode {
        case .light:
            return Color(red: 170.0 / 255.0, green: 170.0 / 255.0, blue: 170.0 / 255.0).opacity(0.35)
        case .dark:
            return Color.white.opacity(0.12)
        }
    }

    static func cardShadow(for mode: DesktopThemeMode) -> Color {
        switch mode {
        case .light:
            return Color.black.opacity(0.08)
        case .dark:
            return Color.white.opacity(0.10)
        }
    }

    static func softShadow(for mode: DesktopThemeMode) -> Color {
        switch mode {
        case .light:
            return Color.black.opacity(0.08)
        case .dark:
            return Color.white.opacity(0.10)
        }
    }

    static func controlShadow(for mode: DesktopThemeMode) -> Color {
        switch mode {
        case .light:
            return Color.black.opacity(0.12)
        case .dark:
            return Color.white.opacity(0.16)
        }
    }

    static func documentBlock(for mode: DesktopThemeMode) -> Color {
        neutralCardColor(.color3, for: mode)
    }

    static func cardBorder(for mode: DesktopThemeMode) -> Color {
        neutralCardColor(.color3, for: mode)
    }

    static func cardStroke(for mode: DesktopThemeMode) -> Color {
        switch mode {
        case .light:
            return Color.black.opacity(0.09)
        case .dark:
            return Color.white.opacity(0.11)
        }
    }

    static func cardElevationShadow(for mode: DesktopThemeMode) -> Color {
        switch mode {
        case .light:
            return Color.black.opacity(0.055)
        case .dark:
            return Color.black.opacity(0.28)
        }
    }

    static func aiAccentForeground(for accent: DesktopAccentColor, in mode: DesktopThemeMode) -> Color {
        brand(for: accent, in: mode)
    }

    static func aiAccentBackground(for accent: DesktopAccentColor, in mode: DesktopThemeMode) -> Color {
        brand(for: accent, in: mode).opacity(mode == .dark ? 0.20 : 0.11)
    }

    static func aiAccentBorder(for accent: DesktopAccentColor, in mode: DesktopThemeMode) -> Color {
        brand(for: accent, in: mode).opacity(mode == .dark ? 0.42 : 0.28)
    }

    static func selectionControlFill(_ selection: SelectionState, for mode: DesktopThemeMode) -> Color {
        switch selection {
        case .empty:
            return documentBlock(for: mode)
        case .partial:
            return statusWarning(for: mode).opacity(mode == .dark ? 0.38 : 0.32)
        case .full:
            return statusSuccess(for: mode).opacity(mode == .dark ? 0.36 : 0.30)
        }
    }

    static func selectionControlText(_ selection: SelectionState, for mode: DesktopThemeMode) -> Color {
        switch selection {
        case .empty:
            return textPrimary(for: mode).opacity(mode == .dark ? 0.92 : 0.82)
        case .partial:
            return statusWarning(for: mode)
        case .full:
            return statusSuccess(for: mode)
        }
    }

    private enum NeutralCardColor {
        case color1
        case color2
        case color3
        case color4
    }

    private static func neutralCardColor(_ color: NeutralCardColor, for mode: DesktopThemeMode) -> Color {
        switch (mode, color) {
        case (.light, .color1):
            return grayscaleColor(253)
        case (.light, .color2):
            return grayscaleColor(249)
        case (.light, .color3):
            return grayscaleColor(242)
        case (.dark, .color1):
            return grayscaleColor(14)
        case (.dark, .color2):
            return grayscaleColor(21)
        case (.dark, .color3):
            return grayscaleColor(34)
        case (.light, .color4):
            return grayscaleColor(230)
        case (.dark, .color4):
            return grayscaleColor(53)
        }
    }

    static func scopePillBackground(isSelected: Bool, for mode: DesktopThemeMode) -> Color {
        neutralCardColor(.color1, for: mode).opacity(
            isSelected
                ? 1.0
                : (mode == .dark ? 0.58 : 0.72)
        )
    }

    static func scopePillBorder(for mode: DesktopThemeMode) -> Color {
        neutralCardColor(.color4, for: mode)
    }

    private static func grayscaleColor(_ value: Double) -> Color {
        let channel = value / 255.0
        return Color(red: channel, green: channel, blue: channel)
    }
}

private struct WindowFirstResponderResetter: NSViewRepresentable {
    let resetToken: Int

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context _: Context) -> NSView {
        NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard context.coordinator.lastResetToken != resetToken else {
            return
        }

        context.coordinator.lastResetToken = resetToken

        DispatchQueue.main.async {
            guard let window = nsView.window else {
                return
            }

            window.initialFirstResponder = nil
            window.endEditing(for: nil)
            window.makeFirstResponder(nil)
        }
    }

    final class Coordinator {
        var lastResetToken: Int?
    }
}
