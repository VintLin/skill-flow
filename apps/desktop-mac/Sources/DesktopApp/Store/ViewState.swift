import Foundation

struct ViewState {
    var currentRoute: DesktopRoute = .home
    var selectedSourceId: String?
    var selectedHomeAgentFilterId: String? = nil
    var selectedHomeStatusFilterId: String = "all"
    var selectedHomeSourceTypeFilterId: String = "all"
    var expandedHomeSidebarSectionIds: Set<String> = []
    var homeLayout: HomeLayoutMode = .cards
    var homeGroupingMode: HomeGroupingMode = .source
    var collapsedAuthorKeys: Set<String> = []
    var lastAgentViewId: String?
    var collapsedMatrixGroupIds: Set<String> = []
    var isHomeBulkSelectionMode = false
    var selectedHomeSourceIds: Set<String> = []
}
