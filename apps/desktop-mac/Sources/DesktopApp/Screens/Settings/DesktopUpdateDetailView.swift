import SwiftUI

struct DesktopUpdateDetailView: View {
    @Bindable var viewModel: SettingsViewModel
    let theme: DesktopThemeMode
    let onClose: () -> Void
    var isCompact: Bool = false

    private var locale: Locale { viewModel.selectedLocale }
    private var snapshot: AppUpdateSnapshot { viewModel.updateSnapshot }
    private var accent: DesktopAccentColor { viewModel.currentAccent }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(t("settings.row.check_updates.title"))
                        .font(.system(size: 18, weight: .semibold))
                    Text(versionSummary)
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                }
                Spacer()
                secondaryButton(t("common.action.close"), action: onClose)
            }

            statusContent

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if snapshot.releaseNotesState == .loading {
                        ProgressView(t("settings.update.release_notes.loading"))
                    } else if snapshot.releaseNotes.isEmpty {
                        Text(t("settings.update.release_notes.unavailable"))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                    } else {
                        MarkdownDocumentView(model: .init(document: releaseNotesDocument), theme: theme)
                            .equatable()
                    }
                    if let detail = snapshot.failure?.detailMessage, !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                secondaryButton(Self.openReleasesButtonTitle(locale: locale)) { viewModel.updater.openReleasePage() }
                Spacer()
                actionButtons
            }
        }
        .padding(20)
        .frame(minWidth: isCompact ? 0 : 520, minHeight: isCompact ? 0 : 360)
        .background(AppTheme.pageBackground(for: theme))
        .environment(\.locale, locale)
    }

    @ViewBuilder
    private var statusContent: some View {
        switch snapshot.phase {
        case .checking:
            ProgressView(t("settings.row.check_updates.description.checking"))
        case let .preparing(_, step):
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: step.progressFraction)
                Text(stepText(step)).font(.system(size: 11, design: .monospaced))
            }
        case let .readyToInstall(_, installability, gate):
            Text(readyText(installability: installability, gate: gate))
                .font(.system(size: 12, weight: .semibold))
        case .installing:
            ProgressView(t("settings.row.check_updates.description.installing"))
        case .restarting:
            ProgressView(t("settings.row.check_updates.description.restarting"))
        default:
            Text(statusText)
                .font(.system(size: 12))
                .foregroundStyle(AppTheme.textMuted(for: theme))
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        switch snapshot.phase {
        case let .available(_, installability):
            if case .manualOnly = installability {
                primaryButton(Self.openReleasesButtonTitle(locale: locale)) { viewModel.updater.openReleasePage() }
            } else {
                primaryButton(t("settings.action.download_update")) { Task { await viewModel.updater.download() } }
            }
        case let .readyToInstall(_, installability, gate):
            switch gate {
            case .blockedByOperation:
                primaryButton(t("settings.action.restart_when_finished")) { Task { await viewModel.updater.install(mode: .whenIdle) } }
            case .waitingForIdle:
                secondaryButton(t("settings.action.cancel_waiting")) { viewModel.updater.cancelPendingRestart() }
                primaryButton(t("settings.action.restart_now")) { Task { await viewModel.updater.install(mode: .now) } }
            case .ready:
                if case .manualOnly = installability {
                    primaryButton(Self.openReleasesButtonTitle(locale: locale)) { viewModel.updater.openReleasePage() }
                } else {
                    primaryButton(t("settings.action.restart_update")) { Task { await viewModel.updater.install(mode: .whenIdle) } }
                }
            }
        case let .failed(failure):
            let title = failure.stage == .check ? t("settings.action.retry_check") : failure.stage == .download ? t("settings.action.retry_download") : t("settings.action.retry_install")
            primaryButton(title) {
                Task {
                    switch failure.stage {
                    case .check: await viewModel.updater.check(trigger: .manual)
                    case .download: await viewModel.updater.download()
                    case .install: await viewModel.updater.install(mode: .whenIdle)
                    }
                }
            }
        default:
            primaryButton(t("settings.action.check_updates")) { Task { await viewModel.updater.check(trigger: .manual) } }
        }
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(AppTheme.brand(for: accent, in: theme))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(AppTheme.surface(for: theme))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                }
        }
        .buttonStyle(.plain)
    }

    private var versionSummary: String {
        guard let target = snapshot.latestVersion else { return snapshot.currentVersion }
        return "\(snapshot.currentVersion) → \(target)"
    }

    private var statusText: String {
        switch snapshot.phase {
        case .idle: return t("settings.row.check_updates.description.idle")
        case .sourceBuild: return t("settings.row.check_updates.description.source_build")
        case .checking: return t("settings.row.check_updates.description.checking")
        case let .upToDate(checkedAt):
            return Self.upToDateStatusText(currentVersion: snapshot.currentVersion, checkedAt: checkedAt, locale: locale)
        case let .newerLocalBuild(version, _): return t("settings.row.check_updates.description.newer_local", version)
        case let .available(release, _): return t("settings.row.check_updates.description.available", release.version)
        case let .preparing(_, step): return stepText(step)
        case let .readyToInstall(release, installability, gate): return readyText(release: release.version, installability: installability, gate: gate)
        case .installing: return t("settings.row.check_updates.description.installing")
        case .restarting: return t("settings.row.check_updates.description.restarting")
        case let .failed(failure): return failure.detailMessage ?? t("settings.row.check_updates.description.failed")
        }
    }

    private func readyText(release: String? = nil, installability: Installability, gate: RestartGate) -> String {
        if gate == .blockedByOperation { return t("settings.row.check_updates.description.blocked") }
        if gate == .waitingForIdle { return t("settings.update.waiting_for_idle") }
        switch installability {
        case .automatic: return t("settings.row.check_updates.description.ready", release ?? snapshot.latestVersion ?? "-")
        case .requiresAdmin: return t("settings.update.installability.requires_admin")
        case let .manualOnly(reason): return t("settings.update.installability.manual_only.\(reason.rawValue)")
        }
    }

    private func stepText(_ step: PrepareStep) -> String {
        switch step {
        case let .downloading(received, total, speed):
            return t("settings.update.progress", "\(Int(step.progressFraction * 100))%", formatBytes(received), formatBytes(total ?? 0), formatBytes(Int64(speed)))
        case let .retrying(attempt, maxAttempts): return t("settings.update.progress.reconnecting", attempt, maxAttempts)
        case .verifyingChecksum: return t("settings.update.stage.checksum")
        case .unpacking: return t("settings.update.stage.unpacking")
        case .verifyingSignature: return t("settings.update.stage.signature")
        }
    }

    private var releaseNotesDocument: DocumentTab {
        DocumentTab(id: "desktop-update-release-notes", title: t("settings.update.release_notes.title"), path: "release-notes.md", metadata: [], content: snapshot.releaseNotes, renderCacheKey: "desktop-update-release-notes-\(snapshot.releaseNotes.utf8.count)", externalURL: snapshot.releaseURL?.absoluteString)
    }

    static func openReleasesButtonTitle(locale: Locale) -> String {
        L10n.string("settings.row.open_releases.title", locale: locale)
    }

    static func upToDateStatusText(
        currentVersion: String,
        checkedAt: Date,
        now: Date = Date(),
        locale: Locale
    ) -> String {
        let base = L10n.string("settings.row.check_updates.description.up_to_date", locale: locale, arguments: [currentVersion])
        let elapsed = now.timeIntervalSince(checkedAt)
        let relativeText: String
        if elapsed < 60 {
            relativeText = L10n.string("settings.update.checked_just_now", locale: locale)
        } else {
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = locale
            formatter.unitsStyle = .full
            relativeText = formatter.localizedString(for: checkedAt, relativeTo: now)
        }
        return "\(base) · \(relativeText)"
    }

    private func formatBytes(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "-" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func t(_ key: String, _ arguments: CVarArg...) -> String {
        L10n.string(key, locale: locale, arguments: arguments)
    }
}
