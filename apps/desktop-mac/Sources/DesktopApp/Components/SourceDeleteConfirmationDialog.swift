import SwiftUI

struct SourceDeleteConfirmationDialog: View {
    let title: String
    let message: String
    let sourceLocator: String?
    let isManagedLocalSource: Bool
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let locale: Locale
    let isCompact: Bool
    let onCancel: () -> Void
    let onConfirm: (SourceRemovalDisposition?) -> Void

    @State private var selectedDisposition: SourceRemovalDisposition = .backup

    init(
        title: String,
        message: String,
        sourceLocator: String?,
        isManagedLocalSource: Bool,
        theme: DesktopThemeMode,
        accent: DesktopAccentColor,
        locale: Locale,
        isCompact: Bool = false,
        onCancel: @escaping () -> Void,
        onConfirm: @escaping (SourceRemovalDisposition?) -> Void
    ) {
        self.title = title
        self.message = message
        self.sourceLocator = sourceLocator
        self.isManagedLocalSource = isManagedLocalSource
        self.theme = theme
        self.accent = accent
        self.locale = locale
        self.isCompact = isCompact
        self.onCancel = onCancel
        self.onConfirm = onConfirm
    }

    init(
        card: GroupCardModel,
        theme: DesktopThemeMode,
        accent: DesktopAccentColor,
        locale: Locale,
        isCompact: Bool = false,
        onCancel: @escaping () -> Void,
        onConfirm: @escaping (SourceRemovalDisposition?) -> Void
    ) {
        self.init(
            title: card.deleteConfirmationTitle(locale: locale),
            message: card.deleteConfirmationMessage(locale: locale),
            sourceLocator: card.sourceLocator,
            isManagedLocalSource: card.isManagedLocalSource,
            theme: theme,
            accent: accent,
            locale: locale,
            isCompact: isCompact,
            onCancel: onCancel,
            onConfirm: onConfirm
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isCompact ? 12 : 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: isCompact ? 13.5 : 14.5, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .fixedSize(horizontal: false, vertical: true)

                Text(message)
                    .font(.system(size: isCompact ? 11.5 : 12, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .fixedSize(horizontal: false, vertical: true)

                if let displayLocator = formattedSourceLocator {
                    Text(displayLocator)
                        .font(.system(size: isCompact ? 10.5 : 11, weight: .regular, design: .monospaced))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppTheme.surface(for: theme))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                        }
                        .padding(.top, 2)
                }
            }

            if isManagedLocalSource {
                VStack(spacing: 6) {
                    dispositionOption(
                        .backup,
                        title: L10n.string("group_card.delete.confirm.action.backup", locale: locale),
                        isDestructive: false
                    )
                    dispositionOption(
                        .restoreOriginal,
                        title: L10n.string("group_card.delete.confirm.action.restore", locale: locale),
                        isDestructive: false
                    )
                    dispositionOption(
                        .trash,
                        title: L10n.string("group_card.delete.confirm.action.trash", locale: locale),
                        isDestructive: true
                    )
                }
            }

            HStack(spacing: 8) {
                Spacer(minLength: 0)

                Button(action: onCancel) {
                    Text(L10n.string("settings.action.cancel", locale: locale))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(AppTheme.surface(for: theme))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .overlay {
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                        }
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)

                Button {
                    onConfirm(isManagedLocalSource ? selectedDisposition : nil)
                } label: {
                    Text(confirmButtonTitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(confirmButtonColor)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(isCompact ? 14 : 18)
        .background(AppTheme.pageBackground(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.75)
        }
    }

    private var formattedSourceLocator: String? {
        guard let raw = sourceLocator?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return (raw as NSString).abbreviatingWithTildeInPath
    }

    private var confirmButtonTitle: String {
        L10n.string("group_card.action.delete", locale: locale)
    }

    private var confirmButtonColor: Color {
        if isManagedLocalSource && selectedDisposition != .trash {
            return AppTheme.brand(for: accent, in: theme)
        }
        return AppTheme.statusError(for: theme)
    }

    private func dispositionOption(
        _ disposition: SourceRemovalDisposition,
        title: String,
        isDestructive: Bool
    ) -> some View {
        let isSelected = selectedDisposition == disposition
        let activeColor = isDestructive
            ? AppTheme.statusError(for: theme)
            : AppTheme.brand(for: accent, in: theme)

        return Button {
            selectedDisposition = disposition
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .strokeBorder(
                        isSelected ? activeColor : AppTheme.cardBorder(for: theme),
                        lineWidth: isSelected ? 4.5 : 1.25
                    )
                    .frame(width: 14, height: 14)

                Text(title)
                    .font(.system(size: isCompact ? 11.5 : 12, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(
                        isDestructive && isSelected
                            ? AppTheme.statusError(for: theme)
                            : AppTheme.textPrimary(for: theme)
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                isSelected
                    ? activeColor.opacity(theme == .dark ? 0.14 : 0.08)
                    : AppTheme.surface(for: theme)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(
                        isSelected ? activeColor.opacity(0.6) : AppTheme.cardBorder(for: theme),
                        lineWidth: isSelected ? 1 : 0.5
                    )
            }
        }
        .buttonStyle(.plain)
    }
}
