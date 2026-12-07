import SwiftUI

struct SettingsScreen: View {
    @Bindable var viewModel: SettingsViewModel
    let theme: DesktopThemeMode
    let detectedTargetIds: [String]
    var routerSummaries: [String: MainViewModel.RouterTargetSummary] = [:]
    var onRefreshRouterSummary: (() async -> Void)? = nil
    var onOpenBackupsFolder: (() -> Void)? = nil
    let onEditCustomAgent: (String) -> Void

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            SettingsView(
                viewModel: viewModel,
                theme: theme,
                detectedTargetIds: detectedTargetIds,
                routerSummaries: routerSummaries,
                onRefreshRouterSummary: onRefreshRouterSummary,
                onOpenBackupsFolder: onOpenBackupsFolder,
                onEditCustomAgent: onEditCustomAgent
            )
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .scrollIndicators(.never)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
