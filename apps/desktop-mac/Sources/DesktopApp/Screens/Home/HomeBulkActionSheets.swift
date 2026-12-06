import SwiftUI

struct HomeBulkTagSheet: View {
    @Binding var title: String
    let theme: DesktopThemeMode
    let onCancel: () -> Void
    let onAdd: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add tag")
                .font(.system(size: 16, weight: .semibold))
            TextField("Tag name", text: $title)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                Button("Add", action: onAdd)
                    .buttonStyle(.borderedProminent)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 320)
        .background(AppTheme.surface(for: theme))
    }
}

struct HomeBulkTargetSheet: View {
    let targetIds: [String]
    @Binding var selectedTargetIds: Set<String>
    let labelForTarget: (String) -> String
    let theme: DesktopThemeMode
    let onCancel: () -> Void
    let onApply: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Set targets")
                .font(.system(size: 16, weight: .semibold))
            ForEach(targetIds, id: \.self) { targetId in
                Toggle(labelForTarget(targetId), isOn: Binding(
                    get: { selectedTargetIds.contains(targetId) },
                    set: { enabled in
                        if enabled { selectedTargetIds.insert(targetId) }
                        else { selectedTargetIds.remove(targetId) }
                    }
                ))
            }
            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                Button("Apply", action: onApply)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(width: 320)
        .background(AppTheme.surface(for: theme))
    }
}
