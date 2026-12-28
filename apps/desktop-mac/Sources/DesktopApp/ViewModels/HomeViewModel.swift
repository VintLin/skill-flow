import Foundation
import Observation

@MainActor
@Observable
final class HomeViewModel {
    private let state: DesktopAppState
    private let workspaceMemoryStore: DesktopWorkspaceMemoryStore
    @ObservationIgnored private var persistViewPreferencesTask: Task<Void, Never>?

    init(state: DesktopAppState, workspaceMemoryStore: DesktopWorkspaceMemoryStore = .makeShared()) {
        self.state = state
        self.workspaceMemoryStore = workspaceMemoryStore
        let preferences = workspaceMemoryStore.loadViewPreferences()
        state.view.homeLayout = preferences.homeLayout
        state.view.lastAgentViewId = preferences.lastAgentViewId
        state.view.collapsedMatrixGroupIds = Set(preferences.collapsedMatrixGroupIds)
        state.view.homeGroupingMode = preferences.homeGroupingMode
        state.view.collapsedAuthorKeys = Set(preferences.collapsedAuthorKeys.map { $0.lowercased() })
        state.view.isHomeBulkSelectionMode = false
    }

    var sourceIds: [String] {
        state.workspace.sourceIds
    }

    var currentRoute: DesktopRoute {
        state.view.currentRoute
    }

    var homeLayout: HomeLayoutMode {
        get { state.view.homeLayout }
        set {
            state.view.homeLayout = newValue
            let lastAgentViewId = state.view.lastAgentViewId
            persistViewPreferencesUpdate { preferences in
                preferences.homeLayout = newValue
                preferences.lastAgentViewId = lastAgentViewId
            }
        }
    }

    var selectedSourceIds: Set<String> {
        get { state.view.selectedHomeSourceIds }
        set { state.view.selectedHomeSourceIds = newValue }
    }

    var isHomeBulkSelectionMode: Bool {
        get { state.view.isHomeBulkSelectionMode }
        set { state.view.isHomeBulkSelectionMode = newValue }
    }

    var collapsedMatrixGroupIds: Set<String> {
        get { state.view.collapsedMatrixGroupIds }
        set {
            state.view.collapsedMatrixGroupIds = newValue
            let updatedGroupIds = Array(newValue)
            let lastAgentViewId = state.view.lastAgentViewId
            persistViewPreferencesUpdate { preferences in
                preferences.collapsedMatrixGroupIds = updatedGroupIds
                preferences.lastAgentViewId = lastAgentViewId
            }
        }
    }

    func flushPendingViewPreferencesPersistence() async {
        await persistViewPreferencesTask?.value
    }

    private func persistViewPreferencesUpdate(_ transform: @escaping @Sendable (inout DesktopViewPreferences) -> Void) {
        let store = workspaceMemoryStore
        let previous = persistViewPreferencesTask
        persistViewPreferencesTask = Task.detached(priority: .utility) {
            await previous?.value
            store.updateViewPreferences(transform)
        }
    }

    func toggleMatrixGroup(_ sourceId: String) {
        var next = collapsedMatrixGroupIds
        if next.contains(sourceId) { next.remove(sourceId) } else { next.insert(sourceId) }
        collapsedMatrixGroupIds = next
    }

    func toggleSelectionMode() {
        state.view.isHomeBulkSelectionMode.toggle()
        if !state.view.isHomeBulkSelectionMode {
            state.view.selectedHomeSourceIds.removeAll()
        }
    }

    func toggleSourceSelection(_ sourceId: String) {
        if state.view.selectedHomeSourceIds.contains(sourceId) {
            state.view.selectedHomeSourceIds.remove(sourceId)
        } else {
            state.view.selectedHomeSourceIds.insert(sourceId)
        }
    }

    func clearSelectionForScopeChange() {
        state.view.selectedHomeSourceIds.removeAll()
        state.view.isHomeBulkSelectionMode = false
    }
}
