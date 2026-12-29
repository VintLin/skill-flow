import SwiftUI

/// Non-observable scroll activity gate shared via SwiftUI Environment.
/// Updating `isScrolling` during `onScrollPhaseChange` intentionally triggers ZERO SwiftUI
/// view invalidations, while allowing hover handlers inside dense grids to skip transient
/// hover/task churn while content scrolls beneath a stationary pointer.
final class HomeScrollInteractionGate: @unchecked Sendable {
    static let idle = HomeScrollInteractionGate()
    @MainActor private(set) var isScrolling: Bool = false
    @MainActor private var pendingHoverResumeHandlers: [UUID: @MainActor () -> Void] = [:]

    nonisolated init() {}

    @MainActor
    func setScrolling(_ scrolling: Bool) {
        guard isScrolling != scrolling else { return }
        isScrolling = scrolling
        if !scrolling, !pendingHoverResumeHandlers.isEmpty {
            let handlers = Array(pendingHoverResumeHandlers.values)
            pendingHoverResumeHandlers.removeAll(keepingCapacity: true)
            for handler in handlers {
                handler()
            }
        }
    }

    @MainActor
    func registerPendingHoverResume(token: UUID, handler: @escaping @MainActor () -> Void) {
        pendingHoverResumeHandlers[token] = handler
    }

    @MainActor
    func clearPendingHoverResume(token: UUID) {
        pendingHoverResumeHandlers.removeValue(forKey: token)
    }
}

private struct HomeScrollInteractionGateKey: EnvironmentKey {
    static let defaultValue: HomeScrollInteractionGate = .idle
}

extension EnvironmentValues {
    var homeScrollInteractionGate: HomeScrollInteractionGate {
        get { self[HomeScrollInteractionGateKey.self] }
        set { self[HomeScrollInteractionGateKey.self] = newValue }
    }
}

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
        DesktopMotionButtonStyledLabel(
            label: configuration.label,
            kind: kind,
            theme: theme,
            accent: accent,
            isEnabled: isEnabled,
            isActive: isActive,
            isPressed: configuration.isPressed
        )
    }
}

private struct DesktopMotionButtonStyledLabel<Label: View>: View {
    let label: Label
    let kind: DesktopMotionButtonKind
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let isEnabled: Bool
    let isActive: Bool
    let isPressed: Bool

    @State private var isHovered = false

    private var overlayOpacity: Double {
        guard isEnabled, !isActive else { return 0 }
        return isHovered ? DesktopMotionTokens.rowHoverOpacityDelta : 0
    }

    private var scale: CGFloat {
        guard isEnabled else { return 1 }
        return isPressed ? DesktopMotionTokens.buttonPressScale : 1
    }

    var body: some View {
        label
            .scaleEffect(scale)
            .overlay {
                if overlayOpacity > 0 {
                    RoundedRectangle(cornerRadius: kind.cornerRadius)
                        .fill(AppTheme.toolbarButtonBackground(for: theme))
                        .opacity(overlayOpacity)
                }
            }
            .animation(.easeOut(duration: DesktopMotionTokens.hoverDuration), value: isHovered)
            .animation(.easeInOut(duration: DesktopMotionTokens.pressDuration), value: isPressed)
            .onHover { hovering in
                guard isEnabled, !isActive else {
                    if isHovered { isHovered = false }
                    return
                }
                if isHovered != hovering { isHovered = hovering }
            }
    }
}

/// Lightweight button style for high-density grid card controls (chips, switches, actions).
/// Preserves native SwiftUI Button semantics (keyboard focus, activation, disabled state,
/// accessibility traits) without allocating per-chip hover tracking areas or animations.
private struct DesktopGridCompactButtonStyle: ButtonStyle {
    let isEnabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(isEnabled && configuration.isPressed ? DesktopMotionTokens.chipPressScale : 1)
            .opacity(isEnabled && configuration.isPressed ? 0.88 : 1)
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

    func desktopGridCompactButton(isEnabled: Bool) -> some View {
        buttonStyle(DesktopGridCompactButtonStyle(isEnabled: isEnabled))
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
        DesktopMotionChipStyledLabel(
            label: configuration.label,
            theme: theme,
            accent: accent,
            isEnabled: isEnabled,
            isSelected: isSelected,
            isPressed: configuration.isPressed
        )
    }
}

private struct DesktopMotionChipStyledLabel<Label: View>: View {
    let label: Label
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let isEnabled: Bool
    let isSelected: Bool
    let isPressed: Bool

    @State private var isHovered = false

    private var scale: CGFloat {
        guard isEnabled else { return 1 }
        return isPressed ? DesktopMotionTokens.chipPressScale : 1
    }

    private var overlayOpacity: Double {
        guard isEnabled else { return 0 }
        if isSelected {
            return isHovered ? 0.03 : 0
        }
        return isHovered ? DesktopMotionTokens.rowHoverOpacityDelta : 0
    }

    var body: some View {
        label
            .scaleEffect(scale)
            .overlay {
                if overlayOpacity > 0 {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(AppTheme.toolbarButtonBackground(for: theme))
                        .opacity(overlayOpacity)
                }
            }
            .animation(.easeOut(duration: DesktopMotionTokens.hoverDuration), value: isHovered)
            .animation(.easeInOut(duration: DesktopMotionTokens.pressDuration), value: isPressed)
            .onHover { hovering in
                guard isEnabled else {
                    if isHovered { isHovered = false }
                    return
                }
                if isHovered != hovering { isHovered = hovering }
            }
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
