import SwiftUI

struct DesktopUpdateDetailView: View {
    @Environment(\.locale) private var locale
    @Bindable var viewModel: SettingsViewModel
    let theme: DesktopThemeMode
    let onClose: () -> Void
    var isCompact: Bool = false

    @State private var isConfirmationPresented = false

    private var accent: DesktopAccentColor {
        viewModel.currentAccent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(t("settings.row.check_updates.title"))
                        .font(.system(size: 18, weight: .semibold))
                    Text(statusText)
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                }
                Spacer()
                Button(t("common.action.close")) {
                    onClose()
                }
                .buttonStyle(.bordered)
            }

            if viewModel.updateStatus == .downloading {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: viewModel.updateProgress)
                    Text("\(Int(viewModel.updateProgress * 100))% · \(formatBytes(viewModel.updateDownloadedBytes)) / \(formatBytes(viewModel.updateTotalBytes)) · \(formatBytes(Int64(viewModel.updateDownloadSpeed)))/s")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(viewModel.releaseNotes, id: \.version) { release in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) {
                                Text(release.version)
                                    .font(.system(size: 13, weight: .semibold))
                                if let publishedAt = release.publishedAt {
                                    Text(publishedAt.formatted(date: .abbreviated, time: .omitted))
                                        .font(.system(size: 11))
                                        .foregroundStyle(AppTheme.textMuted(for: theme))
                                }
                            }
                        Text(release.notes.isEmpty || viewModel.releaseNotesUnavailable ? t("settings.row.release_notes.unavailable") : release.notes)
                                .font(.system(size: 12))
                                .foregroundStyle(AppTheme.textMuted(for: theme))
                                .textSelection(.enabled)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                Button(t("settings.action.open_releases")) {
                    viewModel.openReleasePage()
                }
                .buttonStyle(.bordered)
                Spacer()
                Button(actionTitle) {
                    handleAction()
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.brand(for: accent, in: theme))
                .disabled(isActionDisabled || viewModel.isInstallBlocked)
            }
        }
        .padding(20)
        .frame(minWidth: isCompact ? 0 : 520, minHeight: isCompact ? 0 : 360)
        .background(AppTheme.pageBackground(for: theme))
        .alert(
            t("settings.update.confirm.title"),
            isPresented: $isConfirmationPresented
        ) {
            Button(t("settings.update.confirm.later"), role: .cancel) {}
            Button(t("settings.update.confirm.restart")) {
                Task { await viewModel.installUpdate() }
            }
        } message: {
            Text(t("settings.update.confirm.message", viewModel.latestVersion ?? "-"))
        }
    }

    private var actionTitle: String {
        switch viewModel.updateStatus {
        case .available, .updateAvailable:
            return t("settings.action.download_update")
        case .readyToInstall:
            return t("settings.action.restart_update")
        case .failed:
            return viewModel.updateFailureKind == .download ? t("settings.action.retry_download") : t("settings.action.retry_check")
        default:
            return t("settings.action.check_updates")
        }
    }

    private var isActionDisabled: Bool {
        [.checking, .downloading, .downloaded, .verifying, .installing, .restarting].contains(viewModel.updateStatus)
    }

    private var statusText: String {
        if viewModel.isInstallBlocked {
            return t("settings.row.check_updates.description.blocked")
        }
        switch viewModel.updateStatus {
        case .idle:
            return t("settings.row.check_updates.description.idle")
        case .checking:
            return t("settings.row.check_updates.description.checking")
        case .available, .updateAvailable:
            return t("settings.row.check_updates.description.available", viewModel.latestVersion ?? "-")
        case .downloading:
            return t("settings.row.check_updates.description.downloading")
        case .downloaded:
            return t("settings.row.check_updates.description.downloaded")
        case .verifying:
            return t("settings.row.check_updates.description.verifying")
        case .readyToInstall:
            return t("settings.row.check_updates.description.ready", viewModel.latestVersion ?? "-")
        case .installing:
            return t("settings.row.check_updates.description.installing")
        case .restarting:
            return t("settings.row.check_updates.description.restarting")
        case .installerOpened:
            return t("settings.row.check_updates.description.installer_opened")
        case .failed:
            return viewModel.updateFailureKind == .download
                ? t("settings.row.check_updates.description.download_failed")
                : t("settings.row.check_updates.description.failed")
        case .upToDate:
            return t("settings.row.check_updates.description.up_to_date", viewModel.currentVersion)
        case .runningNewerBuild:
            return t("settings.row.check_updates.description.newer_local", viewModel.latestVersion ?? "-")
        }
    }

    private func handleAction() {
        switch viewModel.updateStatus {
        case .available, .updateAvailable:
            Task { await viewModel.downloadUpdate() }
        case .readyToInstall:
            isConfirmationPresented = true
        case .failed where viewModel.updateFailureKind == .download:
            Task { await viewModel.downloadUpdate() }
        case .failed, .idle, .upToDate, .runningNewerBuild, .installerOpened:
            Task { await viewModel.checkForUpdates() }
        case .checking, .downloading, .downloaded, .verifying, .installing, .restarting:
            break
        }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "-" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func t(_ key: String, _ arguments: CVarArg...) -> String {
        L10n.string(key, locale: locale, arguments: arguments)
    }
}
