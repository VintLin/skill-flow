import SwiftUI

struct NewLocalSkillSheet: View {
    @Binding var name: String
    @Binding var description: String
    @Binding var enabledTargets: Set<String>
    let targetIds: [String]
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let onCancel: () -> Void
    let onCreate: () -> Void
    let t: (String) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(t("detail.skill.create_title"))
                .font(.system(size: 17, weight: .semibold))
            TextField(t("detail.skill.name"), text: $name)
                .textFieldStyle(.roundedBorder)
            TextField(t("detail.skill.description"), text: $description, axis: .vertical)
                .lineLimit(3...6)
                .textFieldStyle(.roundedBorder)

            Text(t("detail.skill.targets"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AppTheme.textMuted(for: theme))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                ForEach(targetIds, id: \.self) { target in
                    Button {
                        if enabledTargets.contains(target) {
                            enabledTargets.remove(target)
                        } else {
                            enabledTargets.insert(target)
                        }
                    } label: {
                        Text(target)
                            .font(.system(size: 11, weight: .medium))
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .background(enabledTargets.contains(target)
                                ? AppTheme.brand(for: accent, in: theme).opacity(0.18)
                                : AppTheme.documentBlock(for: theme))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack {
                Spacer()
                Button(t("settings.action.cancel"), action: onCancel)
                Button(t("detail.skill.create"), action: onCreate)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(minWidth: 520)
        .background(AppTheme.pageBackground(for: theme))
    }
}
