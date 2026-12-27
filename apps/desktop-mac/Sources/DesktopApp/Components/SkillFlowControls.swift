import SwiftUI

struct SkillFlowSwitchToggleStyle: ToggleStyle {
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor

    private let trackWidth: CGFloat = 38
    private let trackHeight: CGFloat = 22
    private let thumbSize: CGFloat = 18

    func makeBody(configuration: Configuration) -> some View {
        SwitchBody(
            configuration: configuration,
            theme: theme,
            accent: accent,
            trackWidth: trackWidth,
            trackHeight: trackHeight,
            thumbSize: thumbSize
        )
    }

    private struct SwitchBody: View {
        let configuration: Configuration
        let theme: DesktopThemeMode
        let accent: DesktopAccentColor
        let trackWidth: CGFloat
        let trackHeight: CGFloat
        let thumbSize: CGFloat

        @State private var isHovered = false

        var body: some View {
            let isOn = configuration.isOn
            let activeFill = AppTheme.brand(for: accent, in: theme)
            let inactiveFill = theme == .dark
                ? Color.white.opacity(isHovered ? 0.19 : 0.14)
                : Color.black.opacity(isHovered ? 0.14 : 0.10)

            Button {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.84)) {
                    configuration.isOn.toggle()
                }
            } label: {
                ZStack(alignment: isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(isOn ? activeFill : inactiveFill)
                        .overlay {
                            Capsule()
                                .stroke(
                                    isOn
                                        ? activeFill.opacity(0.25)
                                        : AppTheme.cardBorder(for: theme),
                                    lineWidth: 0.5
                                )
                        }

                    Circle()
                        .fill(Color.white)
                        .frame(width: thumbSize, height: thumbSize)
                        .shadow(
                            color: Color.black.opacity(theme == .dark ? 0.34 : 0.16),
                            radius: 1.5,
                            x: 0,
                            y: 0.75
                        )
                        .padding(2)
                }
                .frame(width: trackWidth, height: trackHeight)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .accessibilityRepresentation {
                Toggle(isOn: configuration.$isOn) {
                    configuration.label
                }
            }
        }
    }
}

struct SkillFlowSegmentedOption<Selection: Hashable>: Identifiable {
    let value: Selection
    let title: String

    var id: Selection { value }
}

struct SkillFlowSegmentedControl<Selection: Hashable>: View {
    enum Size {
        case regular
        case compact

        var height: CGFloat {
            switch self {
            case .regular: return 32
            case .compact: return 26
            }
        }

        var outerRadius: CGFloat {
            switch self {
            case .regular: return 8
            case .compact: return 7
            }
        }

        var innerRadius: CGFloat {
            switch self {
            case .regular: return 6
            case .compact: return 5
            }
        }

        var fontSize: CGFloat {
            switch self {
            case .regular: return 11.5
            case .compact: return 10.5
            }
        }

        var inset: CGFloat {
            switch self {
            case .regular: return 2.5
            case .compact: return 2
            }
        }
    }

    @Binding var selection: Selection
    let options: [SkillFlowSegmentedOption<Selection>]
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    var size: Size = .regular

    @State private var hoveredValue: Selection?

    var body: some View {
        let brand = AppTheme.brand(for: accent, in: theme)
        let selectedOverlay = brand.opacity(theme == .dark ? 0.22 : 0.12)
        let selectedBorder = brand.opacity(theme == .dark ? 0.44 : 0.30)

        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = selection == option.value
                let isHovered = hoveredValue == option.value

                Button {
                    guard selection != option.value else { return }
                    withAnimation(.spring(response: 0.20, dampingFraction: 0.86)) {
                        selection = option.value
                    }
                } label: {
                    Text(option.title)
                        .font(.system(size: size.fontSize, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(
                            isSelected
                                ? brand
                                : (isHovered ? AppTheme.textPrimary(for: theme) : AppTheme.textMuted(for: theme))
                        )
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: size.innerRadius)
                                    .fill(AppTheme.surface(for: theme))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: size.innerRadius)
                                            .fill(selectedOverlay)
                                    }
                                    .overlay {
                                        RoundedRectangle(cornerRadius: size.innerRadius)
                                            .stroke(selectedBorder, lineWidth: 0.5)
                                    }
                                    .shadow(
                                        color: Color.black.opacity(theme == .dark ? 0.18 : 0.04),
                                        radius: 1.5,
                                        x: 0,
                                        y: 0.5
                                    )
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: size.innerRadius))
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    hoveredValue = hovering ? option.value : (hoveredValue == option.value ? nil : hoveredValue)
                }
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(size.inset)
        .frame(height: size.height)
        .background(AppTheme.pageBackground(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: size.outerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: size.outerRadius)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }
}
