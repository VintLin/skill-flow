import SwiftUI

enum DesktopMotionTokens {
    static let buttonPressScale: CGFloat = 0.97
    static let chipPressScale: CGFloat = 0.985
    static let hoverDuration = 0.14
    static let pressDuration = 0.10
    static let rowHoverOpacityDelta = 0.06
}

enum DesktopMotionButtonKind {
    case icon
    case primary
    case subtle

    var cornerRadius: CGFloat {
        switch self {
        case .icon, .primary:
            return 8
        case .subtle:
            return 7
        }
    }
}

enum DesktopMotionChipKind {
    case tab
    case `switch`
    case pill
}

enum DesktopCardClickPolicy {
    case home
    case importSearch
    case menu

    /// Whole-card open is intentionally disabled: detail navigation is header-scoped only
    /// (title / byline / stats) to avoid mis-taps on agents, skills, and tags.
    static func allowsWholeCardTap(for policy: DesktopCardClickPolicy) -> Bool {
        false
    }

    var allowsWholeCardTap: Bool {
        Self.allowsWholeCardTap(for: self)
    }
}

private struct DesktopMotionButtonStyle: ButtonStyle {
    let kind: DesktopMotionButtonKind
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let isEnabled: Bool
    let isActive: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(isEnabled && configuration.isPressed ? DesktopMotionTokens.buttonPressScale : 1)
            .opacity(isEnabled && configuration.isPressed ? 0.86 : 1)
    }
}

extension View {
    func desktopMotionButton(
        kind: DesktopMotionButtonKind,
        theme: DesktopThemeMode,
        accent: DesktopAccentColor,
        isEnabled: Bool,
        isActive: Bool = false
    ) -> some View {
        buttonStyle(
            DesktopMotionButtonStyle(
                kind: kind,
                theme: theme,
                accent: accent,
                isEnabled: isEnabled,
                isActive: isActive
            )
        )
    }

    func desktopMotionCard(
        theme: DesktopThemeMode,
        accent: DesktopAccentColor,
        isEnabled: Bool
    ) -> some View {
        modifier(
            DesktopMotionCardScaleModifier(
                theme: theme,
                accent: accent,
                isEnabled: isEnabled
            )
        )
    }

    func desktopMotionChip(
        kind _: DesktopMotionChipKind,
        theme: DesktopThemeMode,
        accent: DesktopAccentColor,
        isEnabled: Bool,
        isSelected: Bool
    ) -> some View {
        buttonStyle(
            DesktopMotionChipStyle(
                theme: theme,
                accent: accent,
                isEnabled: isEnabled,
                isSelected: isSelected
            )
        )
    }

    func desktopRowHover(
        theme: DesktopThemeMode,
        accent: DesktopAccentColor,
        isEnabled: Bool,
        isSelected: Bool = false
    ) -> some View {
        modifier(
            DesktopRowHoverPassthroughModifier(
                theme: theme,
                accent: accent,
                isEnabled: isEnabled,
                isSelected: isSelected
            )
        )
    }
}

private struct DesktopMotionCardScaleModifier: ViewModifier {
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let isEnabled: Bool

    func body(content: Content) -> some View {
        content
    }
}

private struct DesktopMotionChipStyle: ButtonStyle {
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let isEnabled: Bool
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(isEnabled && configuration.isPressed ? DesktopMotionTokens.chipPressScale : 1)
            .opacity(isEnabled && configuration.isPressed ? 0.88 : 1)
    }
}

private struct DesktopRowHoverPassthroughModifier: ViewModifier {
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let isEnabled: Bool
    let isSelected: Bool

    func body(content: Content) -> some View {
        content
    }
}
