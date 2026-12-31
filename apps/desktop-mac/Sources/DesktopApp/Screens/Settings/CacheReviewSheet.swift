import SwiftUI

struct CacheReviewPresentation: ViewModifier {
    @Environment(\.appearsActive) private var appearsActive
    @Bindable var cache: DesktopCacheMaintenance
    @Environment(\.locale) private var locale

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if case .suggested(let count, let bytes) = cache.phase, !cache.isPresented {
                    HStack {
                        let size = bytes.formatted(.byteCount(style: .file).locale(locale))
                        Text(L10n.string("cache.prompt", locale: locale, arguments: [String(count), size]))
                        Spacer()
                        Button(L10n.string("cache.dismiss", locale: locale)) {
                            cache.reset()
                            Task { await cache.suggestionAppeared() }
                        }
                        Button(L10n.string("settings.action.clear_cache", locale: locale)) {
                            cache.isPresented = true
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(12)
                    .background(.bar)
                    .task(id: appearsActive) {
                        guard appearsActive, NSApp?.mainWindow?.isVisible == true else { return }
                        await cache.suggestionAppeared()
                    }
                }
            }
            .sheet(isPresented: $cache.isPresented, onDismiss: cache.reset) {
                CacheReviewSheet(cache: cache)
                    .environment(\.locale, locale)
            }
    }
}

struct CacheReviewSheet: View {
    @Bindable var cache: DesktopCacheMaintenance
    @Environment(\.locale) private var locale

    private func t(_ key: String, _ arguments: String...) -> String {
        L10n.string(key, locale: locale, arguments: arguments)
    }

    private func size(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file).locale(locale))
    }

    private var busy: Bool {
        switch cache.phase {
        case .loading, .clearing: true
        default: false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(t("settings.row.clear_cache.title")).font(.title2.bold())
                Spacer()
                Button(t("common.action.refresh")) {
                    Task { await cache.load() }
                }
                .disabled(busy)
            }

            if let receipt = cache.receipt {
                Text(t("cache.receipt", String(receipt.removed), size(receipt.removedBytes),
                       String(receipt.skipped), String(receipt.failed)))
                    .foregroundStyle(receipt.failed > 0 ? Color.orange : Color.primary)
            }

            Divider()
            Group {
                switch cache.phase {
                case .preview(let plan):
                    ScrollView {
                        preview(plan)
                    }
                case .failed(let failure):
                    Text(failureMessage(failure))
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                case .clearing:
                    ProgressView(t("cache.clearing"))
                default:
                    ProgressView(t("cache.scanning"))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()

            HStack {
                if case .preview(let plan) = cache.phase, plan.canConfirm {
                    let selected = cache.groupsToClear.flatMap(plan.eligible)
                    Text(t("cache.selected", size(selected.reduce(0) { $0 + $1.bytes })))
                }
                Spacer()
                Button(t("common.action.close")) { cache.isPresented = false }
                    .keyboardShortcut(.cancelAction)
                    .disabled(busy)
                Button(t("cache.clear"), role: .destructive) {
                    Task { await cache.clearSelected() }
                }
                .disabled(cache.groupsToClear.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 640, height: 500)
        .interactiveDismissDisabled(busy)
        .task { await cache.load(selectEligible: true) }
    }

    private func failureMessage(_ failure: DesktopCacheMaintenance.Failure) -> String {
        switch failure {
        case .changed: t("cache.changed")
        case .recoveryRequired: t("cache.recovery")
        case .other(let detail): t("cache.error", detail)
        }
    }

    private func preview(_ plan: CachePlan) -> some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            if !plan.canConfirm {
                Text(t("cache.incomplete")).foregroundStyle(.orange)
            } else if plan.entries.isEmpty {
                Text(t("cache.empty")).foregroundStyle(.secondary)
            } else {
                Text(t("cache.eligible", size(plan.eligibleBytes))).font(.headline)
            }
            ForEach(CacheGroup.allCases, id: \.self) { group in
                let items = plan.eligible(in: group)
                if !items.isEmpty {
                    HStack(alignment: .firstTextBaseline) {
                        Toggle(t("cache.group.\(group.rawValue)"), isOn: $cache.selectedGroups[contains: group])
                            .disabled(!plan.canConfirm)
                        DisclosureGroup(t("cache.items", String(items.count), size(items.reduce(0) { $0 + $1.bytes }))) {
                            ForEach(items, id: \.path) { entry in
                                entryDetails(entry)
                            }
                        }
                    }
                }
            }

            let legacy = plan.legacy
            if !legacy.isEmpty {
                Divider()
                HStack {
                    Text(t("cache.legacy", size(legacy.reduce(0) { $0 + $1.bytes }))).font(.headline)
                    Spacer()
                    Button(t("cache.reveal")) {
                        NSWorkspace.shared.activateFileViewerSelecting(cache.legacyURLs)
                    }
                    .disabled(cache.legacyURLs.isEmpty)
                }
                Text(t("cache.legacy.help")).foregroundStyle(.secondary)
                ForEach(legacy, id: \.path) { entry in
                    Toggle(isOn: $cache.selectedLegacyPaths[contains: entry.path]) {
                        entryDetails(entry)
                    }
                }
            }

            let protected = plan.entries.filter { $0.disposition == .protected }
            if !protected.isEmpty {
                Divider()
                DisclosureGroup(t("cache.protected", String(protected.count))) {
                    ForEach(protected, id: \.path) { entry in
                        entryDetails(entry)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, 8)
    }

    private func entryDetails(_ entry: CacheEntry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: entry.path).font(.system(.callout, design: .monospaced))
            Text([size(entry.bytes), t("cache.reason.\(entry.reason)"), entry.modifiedAt,
                  entry.pid.map { "PID \($0)" }].compactMap { $0 }.joined(separator: " · "))
                .foregroundStyle(.secondary)
            if let remote = entry.remoteLabel { Text(t("cache.remote", remote)) }
            if let commit = entry.commit { Text(t("cache.commit", commit)) }
            if let changes = entry.changes { Text(t("cache.changes", changes)) }
        }
        .font(.caption)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 3)
    }
}

private extension Set {
    subscript(contains element: Element) -> Bool {
        get { contains(element) }
        set {
            if newValue { insert(element) } else { remove(element) }
        }
    }
}
