import Foundation
import SwiftUI

struct LocalGitAssociationMember: Identifiable, Equatable, Sendable {
    var id: String { sourceId }
    let sourceId: String
    let displayName: String
    let localPath: String
    let skillNames: [String]
    let signalKind: String
    let signalDetail: String
    let contentHash: String?
    let localDiffersFromInstalled: Bool
}

struct LocalGitAssociationGroup: Identifiable, Equatable, Sendable {
    let id: String
    let canonicalRepo: String
    let gitLocator: String
    let owner: String
    let repo: String
    let existingGitSourceId: String?
    let existingGitDisplayName: String?
    let signalKind: String
    let confidence: String
    let signalDetail: String
    let members: [LocalGitAssociationMember]

    var isExistingGitSource: Bool {
        existingGitSourceId != nil
    }

    var isHighConfidence: Bool {
        confidence.lowercased() == "high"
    }

    var hasLocalDifference: Bool {
        members.contains(where: \.localDiffersFromInstalled)
    }

    var memberSourceIds: [String] {
        members.map(\.sourceId)
    }
}

struct LocalGitConversionResult: Equatable, Sendable {
    let targetSourceId: String
    let targetDisplayName: String
    let canonicalRepo: String
    let gitLocator: String
    let createdNewGitSource: Bool
    let mergedLocalSourceIds: [String]
    let matchedSkillNames: [String]
    let migratedTagCount: Int
    let migratedNoteCount: Int
}

enum LocalGitAssociationParser {
    nonisolated static func parseGroups(from response: BridgeResponse) -> [LocalGitAssociationGroup] {
        guard let root = response.data?.value as? [String: Any],
              let rawGroups = root["groups"] as? [[String: Any]] else {
            return []
        }
        return rawGroups.compactMap { parseGroup($0) }
    }

    nonisolated static func parseGroup(_ dict: [String: Any]) -> LocalGitAssociationGroup? {
        guard let id = dict["id"] as? String,
              let canonicalRepo = dict["canonicalRepo"] as? String,
              let gitLocator = dict["gitLocator"] as? String,
              let owner = dict["owner"] as? String,
              let repo = dict["repo"] as? String,
              let signalKind = dict["signalKind"] as? String,
              let confidence = dict["confidence"] as? String,
              let signalDetail = dict["signalDetail"] as? String,
              let rawMembers = dict["members"] as? [[String: Any]] else {
            return nil
        }

        let members: [LocalGitAssociationMember] = rawMembers.compactMap { memberDict in
            guard let sourceId = memberDict["sourceId"] as? String,
                  let displayName = memberDict["displayName"] as? String,
                  let localPath = memberDict["localPath"] as? String else {
                return nil
            }
            let skillNames = (memberDict["skillNames"] as? [String]) ?? []
            return LocalGitAssociationMember(
                sourceId: sourceId,
                displayName: displayName,
                localPath: localPath,
                skillNames: skillNames,
                signalKind: (memberDict["signalKind"] as? String) ?? signalKind,
                signalDetail: (memberDict["signalDetail"] as? String) ?? signalDetail,
                contentHash: memberDict["contentHash"] as? String,
                localDiffersFromInstalled: (memberDict["localDiffersFromInstalled"] as? Bool) ?? false
            )
        }
        guard !members.isEmpty else { return nil }

        return LocalGitAssociationGroup(
            id: id,
            canonicalRepo: canonicalRepo,
            gitLocator: gitLocator,
            owner: owner,
            repo: repo,
            existingGitSourceId: dict["existingGitSourceId"] as? String,
            existingGitDisplayName: dict["existingGitDisplayName"] as? String,
            signalKind: signalKind,
            confidence: confidence,
            signalDetail: signalDetail,
            members: members
        )
    }

    nonisolated static func parseConversionResult(from response: BridgeResponse) -> LocalGitConversionResult? {
        guard let dict = response.data?.value as? [String: Any],
              let targetSourceId = dict["targetSourceId"] as? String,
              let targetDisplayName = dict["targetDisplayName"] as? String,
              let canonicalRepo = dict["canonicalRepo"] as? String,
              let gitLocator = dict["gitLocator"] as? String else {
            return nil
        }
        return LocalGitConversionResult(
            targetSourceId: targetSourceId,
            targetDisplayName: targetDisplayName,
            canonicalRepo: canonicalRepo,
            gitLocator: gitLocator,
            createdNewGitSource: (dict["createdNewGitSource"] as? Bool) ?? false,
            mergedLocalSourceIds: (dict["mergedLocalSourceIds"] as? [String]) ?? [],
            matchedSkillNames: (dict["matchedSkillNames"] as? [String]) ?? [],
            migratedTagCount: (dict["migratedTagCount"] as? Int) ?? 0,
            migratedNoteCount: (dict["migratedNoteCount"] as? Int) ?? 0
        )
    }
}

struct HomeLocalGitAssociationBanner: View {
    let groups: [LocalGitAssociationGroup]
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let locale: Locale
    let onReview: () -> Void
    let onDismiss: () -> Void

    private var localGroupCount: Int {
        groups.reduce(0) { $0 + $1.members.count }
    }

    private func t(_ key: String, _ args: String...) -> String {
        L10n.string(key, locale: locale, arguments: args)
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                .frame(width: 24, height: 24)
                .background(AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.18 : 0.11))
                .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
                Text(t("local_git_assoc.home_banner.title", String(localGroupCount), String(groups.count)))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .lineLimit(1)
                Text(t("local_git_assoc.home_banner.subtitle"))
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button(action: onReview) {
                Text(t("local_git_assoc.home_banner.action"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(AppTheme.brand(for: accent, in: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(t("local_git_assoc.action.dismiss"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(AppTheme.surface(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }
}

struct DetailLocalGitAssociationBanner: View {
    let group: LocalGitAssociationGroup
    let isConverting: Bool
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let locale: Locale
    let onConvert: () -> Void

    @State private var isConfirmPresented = false

    private func t(_ key: String, _ args: String...) -> String {
        L10n.string(key, locale: locale, arguments: args)
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                .frame(width: 26, height: 26)
                .background(AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.18 : 0.11))
                .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(
                        group.isExistingGitSource
                            ? t("local_git_assoc.detail.title_merge", group.canonicalRepo)
                            : t("local_git_assoc.detail.title_convert", group.canonicalRepo)
                    )
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .lineLimit(1)

                    if group.hasLocalDifference {
                        Text(t("local_git_assoc.badge.local_diff"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Color.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(theme == .dark ? 0.18 : 0.12))
                            .clipShape(Capsule())
                    }
                }

                let membersSummary = group.members.count > 1
                    ? t("local_git_assoc.detail.multi_member_hint", String(group.members.count), group.signalDetail)
                    : group.signalDetail
                Text(membersSummary)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                isConfirmPresented = true
            } label: {
                HStack(spacing: 6) {
                    if isConverting {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)
                    }
                    Text(
                        group.isExistingGitSource
                            ? t("local_git_assoc.action.merge_existing")
                            : t("local_git_assoc.action.convert_git")
                    )
                    .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(AppTheme.brand(for: accent, in: theme).opacity(isConverting ? 0.65 : 1))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .disabled(isConverting)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(AppTheme.surface(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
        .alert(
            t("local_git_assoc.confirm.title", group.canonicalRepo),
            isPresented: $isConfirmPresented
        ) {
            Button(
                group.isExistingGitSource
                    ? t("local_git_assoc.action.merge_existing")
                    : t("local_git_assoc.action.convert_git")
            ) {
                onConvert()
            }
            Button(t("settings.action.cancel"), role: .cancel) {}
        } message: {
            Text(
                group.hasLocalDifference
                    ? t("local_git_assoc.confirm.message_with_diff", group.canonicalRepo)
                    : t("local_git_assoc.confirm.message", group.canonicalRepo)
            )
        }
    }
}

struct LocalGitAssociationSheet: View {
    let groups: [LocalGitAssociationGroup]
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let locale: Locale
    let onConvertGroup: @MainActor (LocalGitAssociationGroup) async -> Result<LocalGitConversionResult, Error>
    let onClose: () -> Void

    @State private var selectedGroupIds: Set<String> = []
    @State private var isBatchRunning = false
    @State private var runningGroupId: String?
    @State private var completedGroupIds: Set<String> = []
    @State private var errorByGroupId: [String: String] = [:]

    private func t(_ key: String, _ args: String...) -> String {
        L10n.string(key, locale: locale, arguments: args)
    }

    private var actionableSelectedGroups: [LocalGitAssociationGroup] {
        groups.filter { selectedGroupIds.contains($0.id) && !completedGroupIds.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header with top-right circular close button
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("local_git_assoc.sheet.title"))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                    Text(t("local_git_assoc.sheet.subtitle"))
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                }
                Spacer(minLength: 8)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .frame(width: 26, height: 26)
                        .background(AppTheme.textPrimary(for: theme).opacity(theme == .dark ? 0.08 : 0.06))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .disabled(isBatchRunning)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 14)

            Rectangle()
                .fill(AppTheme.border(for: theme))
                .frame(height: 0.5)

            ScrollView {
                VStack(spacing: 10) {
                    ForEach(groups) { group in
                        groupRow(group)
                    }
                }
                .padding(18)
            }

            Rectangle()
                .fill(AppTheme.border(for: theme))
                .frame(height: 0.5)

            HStack(spacing: 10) {
                Text(t("local_git_assoc.sheet.selected_count", String(actionableSelectedGroups.count)))
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                Spacer(minLength: 8)
                Button(t("settings.action.cancel"), action: onClose)
                    .buttonStyle(.bordered)
                    .disabled(isBatchRunning)
                Button {
                    Task { await runSelectedConversions() }
                } label: {
                    HStack(spacing: 6) {
                        if isBatchRunning {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.75)
                        }
                        Text(t("local_git_assoc.sheet.confirm_batch"))
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.brand(for: accent, in: theme))
                .disabled(isBatchRunning || actionableSelectedGroups.isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 560, height: min(520, max(280, CGFloat(groups.count) * 96 + 150)))
        .background(AppTheme.surface(for: theme))
        .onAppear {
            if selectedGroupIds.isEmpty {
                selectedGroupIds = Set(groups.filter(\.isHighConfidence).map(\.id))
            }
        }
    }

    private func groupRow(_ group: LocalGitAssociationGroup) -> some View {
        let isCompleted = completedGroupIds.contains(group.id)
        let isRunning = runningGroupId == group.id
        let isSelected = selectedGroupIds.contains(group.id)
        let errorMessage = errorByGroupId[group.id]

        return HStack(alignment: .top, spacing: 12) {
            Button {
                guard !isBatchRunning, !isCompleted else { return }
                if isSelected {
                    selectedGroupIds.remove(group.id)
                } else {
                    selectedGroupIds.insert(group.id)
                }
            } label: {
                Image(
                    systemName: isCompleted
                        ? "checkmark.circle.fill"
                        : (isSelected ? "checkmark.square.fill" : "square")
                )
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(
                    isCompleted
                        ? Color.green
                        : (isSelected ? AppTheme.brand(for: accent, in: theme) : AppTheme.textMuted(for: theme))
                )
            }
            .buttonStyle(.plain)
            .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(group.canonicalRepo)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                        .lineLimit(1)

                    Text(
                        group.isExistingGitSource
                            ? t("local_git_assoc.badge.merge_existing")
                            : t("local_git_assoc.badge.new_git")
                    )
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(
                        group.isExistingGitSource
                            ? AppTheme.brand(for: accent, in: theme)
                            : AppTheme.textMuted(for: theme)
                    )
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        (group.isExistingGitSource ? AppTheme.brand(for: accent, in: theme) : AppTheme.textMuted(for: theme))
                            .opacity(theme == .dark ? 0.16 : 0.10)
                    )
                    .clipShape(Capsule())

                    if group.hasLocalDifference {
                        Text(t("local_git_assoc.badge.local_diff"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Color.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(theme == .dark ? 0.18 : 0.12))
                            .clipShape(Capsule())
                    }

                    Spacer(minLength: 4)

                    if isRunning {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)
                    }
                }

                let memberNames = group.members.map(\.displayName).joined(separator: " · ")
                Text(t("local_git_assoc.sheet.members_line", memberNames))
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .lineLimit(2)

                Text(group.signalDetail)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .lineLimit(1)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(Color.red)
                        .lineLimit(2)
                }
            }
        }
        .padding(12)
        .background(AppTheme.detailBodyBackground(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(
                    isSelected && !isCompleted
                        ? AppTheme.brand(for: accent, in: theme).opacity(0.45)
                        : AppTheme.cardBorder(for: theme),
                    lineWidth: isSelected && !isCompleted ? 1 : 0.5
                )
        }
    }

    private func runSelectedConversions() async {
        let targets = actionableSelectedGroups
        guard !targets.isEmpty else { return }
        isBatchRunning = true
        defer {
            isBatchRunning = false
            runningGroupId = nil
        }

        var hadError = false
        for group in targets {
            runningGroupId = group.id
            errorByGroupId.removeValue(forKey: group.id)
            let outcome = await onConvertGroup(group)
            switch outcome {
            case .success:
                completedGroupIds.insert(group.id)
            case .failure(let error):
                hadError = true
                errorByGroupId[group.id] = error.localizedDescription
            }
        }
        if !hadError {
            onClose()
        }
    }
}
