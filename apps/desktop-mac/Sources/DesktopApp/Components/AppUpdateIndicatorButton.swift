import SwiftUI

struct AppUpdateIndicatorButton: View {
    let snapshot: AppUpdateSnapshot
    let updater: DesktopAppUpdater
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let size: CGFloat
    let locale: Locale
    let allowDismiss: Bool
    let onOpen: () -> Void

    private var color: Color {
        Self.usesAccentColor(for: snapshot)
            ? AppTheme.brand(for: accent, in: theme)
            : .orange
    }

    var body: some View {
        if snapshot.showsHeaderIndicator {
            Button(action: onOpen) {
                ZStack(alignment: .bottom) {
                    if let fraction = Self.progressFraction(for: snapshot) {
                        Rectangle()
                            .fill(color.opacity(0.18))
                            .frame(height: size * fraction)
                    }

                    if isBusy {
                        ProgressView()
                            .controlSize(.small)
                            .tint(color)
                    } else {
                        Image(systemName: symbol)
                            .font(.system(size: size * 0.42, weight: .semibold))
                            .foregroundStyle(color)
                    }
                }
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.24))
            }
            .buttonStyle(.plain)
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.24)
                    .stroke(color, lineWidth: 1.25)
            }
            .help(tooltip)
            .contextMenu {
                if allowDismiss {
                    Button(L10n.string("settings.action.hide_for_72_hours", locale: locale)) {
                        updater.setHeaderBadgeDismissed(true)
                    }
                }
            }
        }
    }

    private var isBusy: Bool {
        switch snapshot.phase {
        case .installing, .restarting:
            return true
        default:
            return false
        }
    }

    static func isVisible(for snapshot: AppUpdateSnapshot) -> Bool {
        snapshot.showsHeaderIndicator
    }

    static func progressFraction(for snapshot: AppUpdateSnapshot) -> Double? {
        snapshot.progressFraction
    }

    static func usesAccentColor(for snapshot: AppUpdateSnapshot) -> Bool {
        snapshot.failure == nil
    }

    private var symbol: String {
        switch snapshot.phase {
        case .failed:
            return "exclamationmark.triangle.fill"
        default:
            return "arrow.up"
        }
    }

    private var tooltip: String {
        if let failure = snapshot.failure {
            return failure.detailMessage ?? L10n.string("settings.row.check_updates.description.failed", locale: locale)
        }
        if let step = snapshot.preparationStep {
            switch step {
            case let .downloading(receivedBytes, totalBytes, speed):
                return L10n.string(
                    "settings.update.progress",
                    locale: locale,
                    arguments: [
                        "\(Int(step.progressFraction * 100))%",
                        ByteCountFormatter.string(fromByteCount: receivedBytes, countStyle: .file),
                        ByteCountFormatter.string(fromByteCount: totalBytes ?? 0, countStyle: .file),
                        ByteCountFormatter.string(fromByteCount: Int64(speed), countStyle: .file),
                    ]
                )
            case let .retrying(attempt, maxAttempts):
                return L10n.string("settings.update.progress.reconnecting", locale: locale, arguments: [attempt, maxAttempts])
            case .verifyingChecksum:
                return L10n.string("settings.update.stage.checksum", locale: locale)
            case .unpacking:
                return L10n.string("settings.update.stage.unpacking", locale: locale)
            case .verifyingSignature:
                return L10n.string("settings.update.stage.signature", locale: locale)
            }
        }
        return L10n.string("settings.row.check_updates.title", locale: locale)
    }
}
