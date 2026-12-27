import Foundation

enum DesktopRoute: Equatable {
    case home
    case detail(sourceId: String)
    case importPage
    case virtualGroupOrganizer(selectedGroupId: String? = nil)
    case usage
    case settings
}
