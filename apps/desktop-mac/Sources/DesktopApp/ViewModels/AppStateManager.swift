import Foundation
import Observation

struct DesktopWarningPresentation: Identifiable, Equatable, Sendable {
    let id: String
    let issueCode: String
    let message: PresentationText
}

@MainActor
@Observable
final class AppStateManager {

    // MARK: - 页面导航状态

    var selectedSection: Section = .overview
    var selectedSourceId: String?
    var sourceIds: [String] = []

    var selectedGroupId: String? {
        selectedSourceId
    }

    // MARK: - UI 可见性状态

    var inspectorVisible: Bool = true
    var compactSidebarVisible: Bool = true

    // MARK: - 加载状态

    var loadState: LoadState = .idle
    var isRefreshing: Bool = false
    var updatingSourceIds: Set<String> = []

    // MARK: - Toast 状态

    var toast: ToastState?

    func showToast(style: ToastStyle, message: String) {
        toast = ToastState(style: style, message: message)
    }

    func showToast(style: ToastStyle, text: PresentationText) {
        toast = ToastState(style: style, text: text)
    }

    func presentToast(style: ToastStyle = .neutral, message: String) {
        showToast(style: style, message: message)
    }

    func dismissToast(id: ToastState.ID? = nil) {
        guard let id else {
            toast = nil
            return
        }
        guard toast?.id == id else {
            return
        }
        toast = nil
    }

    // MARK: - 搜索和过滤状态

    var searchQuery: String = ""
    // MARK: - 部署过滤状态

    var deploymentFilterTarget: String = "All"
    var deploymentFilterKind: String = "All"

    // MARK: - 其他 UI 状态

    var pinnedSourceIds: [String] = []
    var healthStatus: HealthStatus = .unknown
    var latestWarnings: [BridgeIssue] = []
    var latestWarningPresentations: [DesktopWarningPresentation] = []
    var pendingDetailRename: PendingDetailRename?
    var doctorIssues: [DoctorIssueRow] = []
    var lastDoctorError: String?

    // MARK: - 状态转换方法

    func selectSource(_ sourceId: String?) {
        selectedSourceId = sourceId
    }

    func clearSearch() {
        searchQuery = ""
    }

    func setLoadState(_ state: LoadState) {
        loadState = state
    }

    func startRefreshing() {
        isRefreshing = true
    }

    func stopRefreshing() {
        isRefreshing = false
    }

    func setUpdatingSourceIds(_ ids: Set<String>) {
        updatingSourceIds = ids
    }

    func isUpdatingCurrentGroup() -> Bool {
        guard let selectedSourceId else {
            return false
        }
        return updatingSourceIds.contains(selectedSourceId)
    }

    func setPinnedSourceIds(_ ids: [String]) {
        pinnedSourceIds = ids
    }

    func togglePinnedSourceId(_ id: String) {
        if pinnedSourceIds.contains(id) {
            pinnedSourceIds.removeAll { $0 == id }
        } else {
            pinnedSourceIds.append(id)
        }
    }

    func setHealthStatus(_ status: HealthStatus) {
        guard healthStatus != status else { return }
        healthStatus = status
    }

    func setLatestWarnings(_ warnings: [BridgeIssue]) {
        if warnings.isEmpty, latestWarnings.isEmpty {
            return
        }
        latestWarnings = warnings
        latestWarningPresentations = warnings.map { warning in
            let presentation = DesktopIssuePresentationCatalog.presentation(forInternalCode: warning.code)
            let message = DesktopIssuePresentationCatalog.successWarningToastText(
                forInternalCode: warning.code,
                locale: PresentationText.presentationLocale
            ) ?? DesktopIssuePresentationCatalog.toastText(
                forInternalCode: warning.code,
                locale: PresentationText.presentationLocale
            )
            return DesktopWarningPresentation(
                id: warning.id,
                issueCode: presentation.issueCode,
                message: message
            )
        }
    }

    func setLastDoctorError(_ error: String?) {
        lastDoctorError = error
    }

    func setDoctorIssues(_ issues: [DoctorIssueRow]) {
        doctorIssues = issues
    }
}
