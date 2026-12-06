import Foundation
import Observation

@MainActor
@Observable
final class HomeViewModel {
    private let state: DesktopAppState
    private let workspaceMemoryStore: DesktopWorkspaceMemoryStore

    init(state: DesktopAppState, workspaceMemoryStore: DesktopWorkspaceMemoryStore = .makeShared()) {
        self.state = state
        self.workspaceMemoryStore = workspaceMemoryStore
        let preferences = workspaceMemoryStore.loadViewPreferences()
        state.view.homeLayout = preferences.homeLayout
        state.view.lastAgentViewId = preferences.lastAgentViewId
        state.view.collapsedMatrixGroupIds = Set(preferences.collapsedMatrixGroupIds)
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
            workspaceMemoryStore.saveViewPreferences(
                DesktopViewPreferences(
                    homeLayout: newValue,
                    lastAgentViewId: state.view.lastAgentViewId,
                    collapsedMatrixGroupIds: Array(state.view.collapsedMatrixGroupIds),
                    isHomeBulkSelectionMode: false
                )
            )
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
            workspaceMemoryStore.saveViewPreferences(
                DesktopViewPreferences(
                    homeLayout: state.view.homeLayout,
                    lastAgentViewId: state.view.lastAgentViewId,
                    collapsedMatrixGroupIds: Array(newValue),
                    isHomeBulkSelectionMode: false
                )
            )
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
