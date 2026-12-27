import Foundation
import Observation

@MainActor
@Observable
final class ICloudSyncCoordinator {
    var isEnabled: Bool {
        didSet {
            guard oldValue != isEnabled else { return }
            localChangeTask?.cancel()
            retryTask?.cancel()
            activeRun?.cancel()
            status = isEnabled ? .idle(lastSyncedAt: lastSyncedAt) : .disabled
        }
    }
    private(set) var status: ICloudSyncStatus
    private(set) var lastSyncedAt: Date?
    private(set) var lastAppliedDigest: String?

    private let adapter: any ICloudDriveStorageAdapter
    private let gateway: any PortableSyncBridgeGateway
    private let watcher: AuthorityStateWatcher
    private let debounceInterval: Duration
    private let retryDelays: [Duration]
    @ObservationIgnored private var activeRun: Task<Bool, Never>?
    @ObservationIgnored private var localChangeTask: Task<Void, Never>?
    @ObservationIgnored private var retryTask: Task<Void, Never>?

    init(
        adapter: any ICloudDriveStorageAdapter = ICloudDriveFileAdapter(),
        gateway: any PortableSyncBridgeGateway,
        watcher: AuthorityStateWatcher = AuthorityStateWatcher(),
        isEnabled: Bool = false,
        debounceInterval: Duration = .milliseconds(500),
        retryDelays: [Duration] = [.seconds(2), .seconds(5), .seconds(15)]
    ) {
        self.adapter = adapter
        self.gateway = gateway
        self.watcher = watcher
        self.isEnabled = isEnabled
        self.debounceInterval = debounceInterval
        self.retryDelays = retryDelays
        status = isEnabled ? .idle(lastSyncedAt: nil) : .disabled
        watcher.onSyncChange = { [weak self] in self?.notifyLocalAuthorityChanged() }
    }

    func seedInitialStatus(enabled: Bool, lastSyncedAt: Date?) {
        if let lastSyncedAt {
            self.lastSyncedAt = lastSyncedAt
        }
        if isEnabled != enabled {
            isEnabled = enabled
        } else if enabled {
            if case .idle = status {
                status = .idle(lastSyncedAt: self.lastSyncedAt)
            }
        } else {
            status = .disabled
        }
    }

    func syncNow() async {
        await sync(retryIndex: 0)
    }

    func notifyLocalAuthorityChanged() {
        guard isEnabled else { return }
        localChangeTask?.cancel()
        localChangeTask = Task { [weak self, debounceInterval] in
            try? await Task.sleep(for: debounceInterval)
            guard !Task.isCancelled else { return }
            await self?.sync(retryIndex: 0, localChange: true)
        }
    }

    private func sync(retryIndex: Int, localChange: Bool = false) async {
        guard isEnabled else { return }
        // Manual requests share an actual sync. A local edit arriving during a
        // push always needs a fresh comparison, even if that push succeeded.
        while let activeRun {
            let didSync = await activeRun.value
            guard isEnabled, !Task.isCancelled else { return }
            if didSync && !activeRun.isCancelled && !localChange { return }
        }
        localChangeTask?.cancel()
        let run = Task {
            defer { activeRun = nil }
            guard !Task.isCancelled else { return false }
            if localChange, watcher.hasExpectedSyncMutation,
               let snapshot = try? await gateway.exportPortableState() {
                guard !Task.isCancelled else { return false }
                if watcher.consumeSuppressedChangeIfMatching(currentDigest: snapshot.contentDigest) { return false }
            }
            guard !Task.isCancelled else { return false }
            retryTask?.cancel()
            await performSync(retryIndex: retryIndex)
            return true
        }
        activeRun = run
        _ = await run.value
    }

    private func performSync(retryIndex: Int) async {
        status = .syncing
        do {
            _ = try await adapter.checkAvailability().get()
            try Task.checkCancellation()
            try await performSyncAttempt(conflictRetriesRemaining: 1, incompleteRetryIndex: retryIndex)
        } catch {
            guard !Task.isCancelled else { return }
            if let reason = error as? ICloudUnavailableReason {
                status = .unavailable(reason: reason)
            } else {
                status = .failed(message: error.localizedDescription)
            }
        }
    }

    private func performSyncAttempt(
        conflictRetriesRemaining: Int,
        incompleteRetryIndex: Int
    ) async throws {
        // No bridge transaction spans cloud I/O or a download retry.
        let remote = try await adapter.readBundle()
        try Task.checkCancellation()
        let digest: String
        let revision: Int
        switch remote {
        case .unavailable(let reason):
            throw reason
        case .incomplete(let pending):
            status = .failed(message: "Waiting for iCloud to download \(pending.count) file(s).")
            scheduleRetry(index: incompleteRetryIndex)
            return
        case .empty:
            let snapshot = try await gateway.exportPortableState()
            try Task.checkCancellation()
            do {
                try await adapter.writeBundle(
                    files: snapshot.files,
                    deletedRelativePaths: [],
                    expectedRemoteToken: nil
                )
            } catch ICloudDriveAdapterError.remoteConflict where conflictRetriesRemaining > 0 {
                try Task.checkCancellation()
                try await performSyncAttempt(
                    conflictRetriesRemaining: conflictRetriesRemaining - 1,
                    incompleteRetryIndex: incompleteRetryIndex
                )
                return
            }
            digest = snapshot.contentDigest
            revision = snapshot.revision
        case .ready(let files, let remoteToken):
            let outcome = try await watcher.trackSyncMutation {
                try await gateway.reconcileRemoteBundle(files: files)
            }
            try Task.checkCancellation()
            let updates = outcome.mergedFiles.filter { files[$0.key] != $0.value }
            let deletions = outcome.deletedRelativePaths.filter { files[$0] != nil }
            if !updates.isEmpty || !deletions.isEmpty {
                do {
                    try await adapter.writeBundle(
                        files: updates,
                        deletedRelativePaths: deletions,
                        expectedRemoteToken: remoteToken
                    )
                } catch ICloudDriveAdapterError.remoteConflict where conflictRetriesRemaining > 0 {
                    try Task.checkCancellation()
                    try await performSyncAttempt(
                        conflictRetriesRemaining: conflictRetriesRemaining - 1,
                        incompleteRetryIndex: incompleteRetryIndex
                    )
                    return
                }
            }
            digest = outcome.mergedContentDigest
            revision = outcome.revision
        }
        try Task.checkCancellation()
        try await gateway.confirmSyncCommit(expectedDigest: digest, revision: revision)
        let now = Date()
        lastAppliedDigest = digest
        lastSyncedAt = now
        status = .synced(at: now)
    }

    private func scheduleRetry(index: Int) {
        guard index < retryDelays.count else { return }
        let delay = retryDelays[index]
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.sync(retryIndex: index + 1)
        }
    }
}
