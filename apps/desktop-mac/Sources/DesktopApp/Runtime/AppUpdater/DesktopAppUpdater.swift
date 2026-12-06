import Foundation
import Observation
import CryptoKit
#if canImport(AppKit)
import AppKit
#endif
#if canImport(Darwin)
import Darwin
#endif

@MainActor
@Observable
final class DesktopAppUpdater {
    private(set) var snapshot: AppUpdateSnapshot

    @ObservationIgnored private let releaseFeed: any ReleaseFeedAdapter
    @ObservationIgnored private let archiveDownloader: any ArchiveDownloadAdapter
    @ObservationIgnored private let bundlePlatform: any BundlePlatformAdapter
    @ObservationIgnored private var store: any UpdateStoreAdapter
    @ObservationIgnored private let currentBundleURL: URL
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let isProtectedOperationActive: @MainActor @Sendable () -> Bool
    @ObservationIgnored private let releasePageOpener: @Sendable (URL) -> Void
    @ObservationIgnored private let externalInstaller: @Sendable (URL) async throws -> Void
    @ObservationIgnored private let checksumLoader: @Sendable (URL) async throws -> Data
    @ObservationIgnored private var applicationTerminator: @MainActor @Sendable () -> Void
    @ObservationIgnored var isTerminationBusy: @MainActor @Sendable () -> Bool
    @ObservationIgnored private var checkTask: Task<Void, Never>?
    @ObservationIgnored private var checkAgain = false
    @ObservationIgnored private var queuedInstall = false
    @ObservationIgnored private var currentRelease: DesktopReleaseSummary?
    @ObservationIgnored private var currentStagedBundleURL: URL?
    @ObservationIgnored private var installedPendingRelaunchVersion: String?
    @ObservationIgnored private var prepareGeneration = 0

    static let latestReleasesURL = URL(string: "https://github.com/VintLin/skill-flow/releases/latest")!

    init(
        currentVersion: String,
        releaseFeed: any ReleaseFeedAdapter,
        archiveDownloader: any ArchiveDownloadAdapter,
        bundlePlatform: any BundlePlatformAdapter,
        store: any UpdateStoreAdapter,
        currentBundleURL: URL = Bundle.main.bundleURL,
        now: @escaping @Sendable () -> Date = { Date() },
        isProtectedOperationActive: @escaping @MainActor @Sendable () -> Bool = { false },
        releasePageOpener: @escaping @Sendable (URL) -> Void = { url in
            #if canImport(AppKit)
            NSWorkspace.shared.open(url)
            #endif
        },
        externalInstaller: @escaping @Sendable (URL) async throws -> Void = { url in
            try await DesktopUpdateInstaller.install(from: url)
        },
        checksumLoader: @escaping @Sendable (URL) async throws -> Data = { url in
            try await URLSession.shared.data(from: url).0
        },
        isTerminationBusy: @escaping @MainActor @Sendable () -> Bool = { false },
        applicationTerminator: (@MainActor @Sendable () -> Void)? = nil
    ) {
        self.releaseFeed = releaseFeed
        self.archiveDownloader = archiveDownloader
        self.bundlePlatform = bundlePlatform
        self.store = store
        self.currentBundleURL = currentBundleURL
        self.now = now
        self.isProtectedOperationActive = isProtectedOperationActive
        self.releasePageOpener = releasePageOpener
        self.externalInstaller = externalInstaller
        self.checksumLoader = checksumLoader
        self.isTerminationBusy = isTerminationBusy
        self.applicationTerminator = applicationTerminator ?? {}
        let preferences = store.preferences
        let dismissed = store.quietUntil.map { $0 > now() } ?? false
        self.snapshot = AppUpdateSnapshot(
            currentVersion: currentVersion,
            isBadgeDismissed: dismissed,
            preferences: preferences
        )
        if applicationTerminator == nil {
            self.applicationTerminator = { [weak self] in
                #if canImport(AppKit)
                DesktopAppUpdater.terminateApplicationForRelaunch(
                    isTerminationBusy: { self?.isTerminationBusy() ?? false }
                )
                #endif
            }
        }
    }

    func bootstrap() async {
        try? bundlePlatform.cleanupStaleStaging()
        guard let pending = store.pendingUpdate else { return }
        guard isNewer(pending.release.version, than: snapshot.currentVersion),
              pending.release.archiveURL != nil,
              let stagedURL = pending.stagedBundleURL,
              FileManager.default.fileExists(atPath: stagedURL.path) else {
            store.pendingUpdate = nil
            return
        }

        let platform = bundlePlatform
        let bundleURL = currentBundleURL
        do {
            try await Task.detached(priority: .utility) {
                try platform.validateStagedBundle(stagedURL, for: bundleURL, release: pending.release)
            }.value
        } catch {
            store.pendingUpdate = nil
            return
        }

        currentRelease = pending.release
        currentStagedBundleURL = stagedURL
        let installability = bundlePlatform.assessInstallability(for: currentBundleURL)
        setSnapshot(
            phase: .readyToInstall(
                release: pending.release,
                installability: installability,
                gate: isProtectedOperationActive() ? .blockedByOperation : .ready
            ),
            releaseNotes: pending.release.notes,
            releaseNotesState: pending.release.notes.isEmpty ? .unavailable : .available
        )
    }

    func check(trigger: UpdateCheckTrigger) async {
        if case .preparing = snapshot.phase {
            checkAgain = true
            return
        }
        if let checkTask {
            await checkTask.value
            return
        }
        if shouldSkip(trigger: trigger) { return }

        let retainedRelease = readyRelease
        let task = Task { [weak self] in
            guard let self else { return }
            await self.performCheck(trigger: trigger, retainedRelease: retainedRelease)
        }
        checkTask = task
        await task.value
        if checkTask != nil { checkTask = nil }
    }

    func download() async {
        guard let release = availableRelease else { return }
        currentRelease = release
        do {
            guard let archiveURL = release.archiveURL else {
                guard let installerURL = release.installerURL else {
                    throw BundlePlatformError.invalidArchive
                }
                try await externalInstaller(installerURL)
                return
            }

            let stagingDirectory = try bundlePlatform.stagingDirectory(for: currentBundleURL)
            let versionDownloadDirectory = stagingDirectory
                .appendingPathComponent("downloads", isDirectory: true)
                .appendingPathComponent(release.version, isDirectory: true)
            try FileManager.default.createDirectory(at: versionDownloadDirectory, withIntermediateDirectories: true)
            let destinationURL = versionDownloadDirectory.appendingPathComponent(archiveURL.lastPathComponent)
            prepareGeneration &+= 1
            let generation = prepareGeneration
            setSnapshot(phase: .preparing(release: release, step: .downloading(receivedBytes: 0, totalBytes: release.assetSize, speedBytesPerSecond: 0)))
            try await archiveDownloader.download(
                from: archiveURL,
                to: destinationURL,
                expectedSize: release.assetSize
            ) { [weak self] progress in
                Task { @MainActor [weak self] in
                    guard let self, self.prepareGeneration == generation,
                          case .preparing = self.snapshot.phase else { return }
                    if let attempt = progress.retryAttempt {
                        self.setSnapshot(phase: .preparing(release: release, step: .retrying(attempt: attempt, maxAttempts: 5)))
                    } else {
                        self.setSnapshot(phase: .preparing(release: release, step: .downloading(
                            receivedBytes: progress.receivedBytes,
                            totalBytes: progress.totalBytes,
                            speedBytesPerSecond: progress.speedBytesPerSecond
                        )))
                    }
                }
            }
            setSnapshot(phase: .preparing(release: release, step: .verifyingChecksum))
            do {
                try await verifyChecksum(archiveURL: destinationURL, release: release)
            } catch {
                try? FileManager.default.removeItem(at: destinationURL)
                throw error
            }
            setSnapshot(phase: .preparing(release: release, step: .unpacking))
            let stagedURL: URL
            do {
                stagedURL = try await bundlePlatform.prepare(archiveURL: destinationURL, release: release) { [weak self] step in
                    Task { @MainActor [weak self] in
                        guard let self, self.prepareGeneration == generation,
                              case .preparing = self.snapshot.phase else { return }
                        self.setSnapshot(phase: .preparing(release: release, step: step))
                    }
                }
            } catch {
                try? FileManager.default.removeItem(at: destinationURL)
                throw error
            }
            prepareGeneration &+= 1
            currentStagedBundleURL = stagedURL
            store.pendingUpdate = PendingUpdate(release: release, archiveURL: destinationURL, stagedBundleURL: stagedURL)
            let installability = bundlePlatform.assessInstallability(for: currentBundleURL)
            setSnapshot(
                phase: .readyToInstall(
                    release: release,
                    installability: installability,
                    gate: isProtectedOperationActive() ? .blockedByOperation : .ready
                )
            )
            if checkAgain {
                checkAgain = false
                await check(trigger: .manual)
            }
        } catch {
            prepareGeneration &+= 1
            setSnapshot(phase: .failed(UpdateFailure(
                stage: .download,
                recovery: .retryDownload,
                detailMessage: error.localizedDescription,
                release: release
            )))
        }
    }

    func install(mode: UpdateInstallMode) async {
        let release: DesktopReleaseSummary
        let installability: Installability
        switch snapshot.phase {
        case let .readyToInstall(readyRelease, readyInstallability, _):
            release = readyRelease
            installability = readyInstallability
        case let .failed(failure) where failure.stage == .install:
            guard let failedRelease = failure.release ?? currentRelease else { return }
            release = failedRelease
            installability = bundlePlatform.assessInstallability(for: currentBundleURL)
        default:
            return
        }
        let alreadySwappedForRelease = installedPendingRelaunchVersion == release.version
        let stagedURL = currentStagedBundleURL ?? store.pendingUpdate?.stagedBundleURL
        guard alreadySwappedForRelease || stagedURL != nil else { return }
        if isProtectedOperationActive() {
            if mode == .whenIdle {
                queuedInstall = true
                setSnapshot(phase: .readyToInstall(release: release, installability: installability, gate: .waitingForIdle))
            } else {
                let currentGate: RestartGate = {
                    if case let .readyToInstall(_, _, gate) = snapshot.phase, gate == .waitingForIdle {
                        return .waitingForIdle
                    }
                    return .blockedByOperation
                }()
                setSnapshot(phase: .readyToInstall(release: release, installability: installability, gate: currentGate))
            }
            return
        }

        if isManualOnly(installability) {
            openReleasePage()
            return
        }

        setSnapshot(phase: .installing(version: release.version))
        let platform = bundlePlatform
        let bundleURL = currentBundleURL
        do {
            if !alreadySwappedForRelease, let stagedURL {
                try await Task.detached(priority: .userInitiated) {
                    try platform.install(stagedBundleURL: stagedURL, currentBundleURL: bundleURL, installability: installability)
                }.value
                installedPendingRelaunchVersion = release.version
                store.pendingUpdate = nil
                currentStagedBundleURL = nil
            }
            setSnapshot(phase: .restarting(version: release.version))
            try bundlePlatform.relaunch(updatedBundleURL: currentBundleURL)
            installedPendingRelaunchVersion = nil
            applicationTerminator()
        } catch BundlePlatformError.userCanceled {
            setSnapshot(phase: .readyToInstall(
                release: release,
                installability: installability,
                gate: isProtectedOperationActive() ? .blockedByOperation : .ready
            ))
        } catch {
            prepareGeneration &+= 1
            setSnapshot(phase: .failed(UpdateFailure(
                stage: .install,
                recovery: .retryInstall,
                detailMessage: error.localizedDescription,
                release: release
            )))
        }
    }

    func notifyProtectedOperationStateChanged() {
        guard case let .readyToInstall(release, installability, gate) = snapshot.phase else { return }
        let active = isProtectedOperationActive()
        if gate == .waitingForIdle, !active, queuedInstall {
            queuedInstall = false
            Task { await self.install(mode: .whenIdle) }
        } else {
            let nextGate: RestartGate = active ? .blockedByOperation : .ready
            if gate != .waitingForIdle {
                setSnapshot(phase: .readyToInstall(release: release, installability: installability, gate: nextGate))
            }
        }
    }

    func cancelPendingRestart() {
        guard case let .readyToInstall(release, installability, gate) = snapshot.phase, gate == .waitingForIdle else { return }
        queuedInstall = false
        setSnapshot(phase: .readyToInstall(
            release: release,
            installability: installability,
            gate: isProtectedOperationActive() ? .blockedByOperation : .ready
        ))
    }

    func setHeaderBadgeDismissed(_ dismissed: Bool) {
        store.quietUntil = dismissed ? now().addingTimeInterval(72 * 60 * 60) : nil
        snapshot = AppUpdateSnapshot(
            currentVersion: snapshot.currentVersion,
            phase: snapshot.phase,
            releaseNotes: snapshot.releaseNotes,
            releaseNotesState: snapshot.releaseNotesState,
            isBadgeDismissed: dismissed,
            preferences: snapshot.preferences
        )
    }

    func updatePreferences(_ preferences: UpdatePreferences) {
        store.preferences = preferences
        snapshot = AppUpdateSnapshot(
            currentVersion: snapshot.currentVersion,
            phase: snapshot.phase,
            releaseNotes: snapshot.releaseNotes,
            releaseNotesState: snapshot.releaseNotesState,
            isBadgeDismissed: snapshot.isBadgeDismissed,
            preferences: preferences
        )
    }

    func openReleasePage() {
        if let release = currentRelease ?? releaseFromPhase {
            releasePageOpener(release.releaseURL)
        } else {
            releasePageOpener(Self.latestReleasesURL)
        }
    }

    #if canImport(AppKit)
    static func terminateApplicationForRelaunch(
        endSheets: @MainActor () -> Void = {
            guard let app = NSApp else { return }
            for window in app.windows {
                for sheet in window.sheets {
                    window.endSheet(sheet)
                }
            }
            if app.modalWindow != nil {
                app.abortModal()
            }
        },
        requestTerminate: @escaping @MainActor @Sendable () -> Void = {
            NSApp?.terminate(nil)
        },
        isTerminationBusy: @escaping @MainActor @Sendable () -> Bool = { false },
        fallbackDelay: Duration = .milliseconds(200),
        retryGraceDelay: Duration = .milliseconds(400),
        forceExit: @escaping @MainActor @Sendable (Int32) -> Void = { Darwin.exit($0) }
    ) {
        // AppKit silently cancels `NSApp.terminate(nil)` while a modal sheet (such as the update detail sheet) is attached.
        endSheets()
        DispatchQueue.main.async {
            requestTerminate()
        }
        // The replacement bundle is already swapped and the detached relaunch helper is waiting on this PID.
        Task { @MainActor in
            try? await Task.sleep(for: fallbackDelay)
            // If ApplicationTerminationCoordinator already accepted termination and is actively cleaning up/recovering,
            // never cut it short with a forced exit.
            guard !isTerminationBusy() else { return }
            requestTerminate()
            try? await Task.sleep(for: retryGraceDelay)
            guard !isTerminationBusy() else { return }
            forceExit(0)
        }
    }
    #endif

    func installOnQuitIfReady() -> Bool {
        guard case let .readyToInstall(release, .automatic, .ready) = snapshot.phase,
              !isProtectedOperationActive(),
              let stagedURL = currentStagedBundleURL ?? store.pendingUpdate?.stagedBundleURL else { return false }
        do {
            return try bundlePlatform.installOnQuit(stagedBundleURL: stagedURL, currentBundleURL: currentBundleURL)
        } catch {
            prepareGeneration &+= 1
            setSnapshot(phase: .failed(UpdateFailure(
                stage: .install,
                recovery: .retryInstall,
                detailMessage: error.localizedDescription,
                release: release
            )))
            return false
        }
    }

    private func performCheck(trigger: UpdateCheckTrigger, retainedRelease: DesktopReleaseSummary?) async {
        if snapshot.currentVersion.isSourceBuild {
            setSnapshot(phase: .sourceBuild)
            return
        }
        setSnapshot(phase: .checking(retainedReady: retainedRelease))
        do {
            let latest = try await releaseFeed.fetchLatestRelease()
            store.lastCheckedAt = now()
            if let retainedRelease, retainedRelease.version == latest.version,
               currentStagedBundleURL != nil {
                let installability = bundlePlatform.assessInstallability(for: currentBundleURL)
                let gate: RestartGate = isProtectedOperationActive() ? .blockedByOperation : .ready
                setSnapshot(phase: .readyToInstall(release: retainedRelease, installability: installability, gate: gate))
                return
            }
            if versionComparison(latest.version, snapshot.currentVersion) == .orderedAscending {
                store.pendingUpdate = nil
                currentRelease = nil
                currentStagedBundleURL = nil
                setSnapshot(
                    phase: .newerLocalBuild(latestVersion: latest.version, releaseURL: latest.releaseURL),
                    releaseNotes: "",
                    releaseNotesState: .unavailable
                )
                return
            }
            guard isNewer(latest.version, than: snapshot.currentVersion) else {
                store.pendingUpdate = nil
                currentRelease = nil
                currentStagedBundleURL = nil
                setSnapshot(phase: .upToDate(checkedAt: now()), releaseNotes: "", releaseNotesState: .unavailable)
                return
            }

            let releases = (try? await releaseFeed.fetchReleaseHistory()) ?? [latest]
            let notes = DesktopReleaseNotesAggregator().aggregate(releases: releases, currentVersion: snapshot.currentVersion)
            let notesState: ReleaseNotesState = notes.isEmpty ? .unavailable : .available
            let installability: Installability
            if latest.archiveURL == nil {
                installability = .manualOnly(.missingArchive)
            } else {
                installability = bundlePlatform.assessInstallability(for: currentBundleURL)
            }
            currentRelease = latest
            currentStagedBundleURL = nil
            store.pendingUpdate = nil
            setSnapshot(
                phase: .available(release: latest, installability: installability),
                releaseNotes: notes,
                releaseNotesState: notesState
            )
            if snapshot.preferences.autoDownload,
               !isManualOnly(installability) {
                await download()
            }
        } catch {
            if let retainedRelease, currentStagedBundleURL != nil {
                let installability = bundlePlatform.assessInstallability(for: currentBundleURL)
                let gate: RestartGate = isProtectedOperationActive() ? .blockedByOperation : .ready
                setSnapshot(phase: .readyToInstall(release: retainedRelease, installability: installability, gate: gate))
            } else {
                setSnapshot(phase: .failed(UpdateFailure(
                    stage: .check,
                    recovery: .retryCheck,
                    detailMessage: error.localizedDescription,
                    release: retainedRelease,
                    isBackgroundCheck: trigger != .manual
                )))
            }
        }
    }

    private func shouldSkip(trigger: UpdateCheckTrigger) -> Bool {
        guard snapshot.currentVersion.isSourceBuild == false else { return false }
        switch trigger {
        case .manual:
            return false
        case .startup:
            guard snapshot.preferences.autoCheck else { return true }
            if let lastCheckedAt = store.lastCheckedAt, now().timeIntervalSince(lastCheckedAt) < 24 * 60 * 60 {
                return true
            }
        case .settingsOpened:
            guard snapshot.preferences.autoCheck else { return true }
            if case let .upToDate(checkedAt) = snapshot.phase,
               now().timeIntervalSince(checkedAt) < 5 * 60 {
                return true
            }
        }
        return false
    }

    private func setSnapshot(
        phase: UpdatePhase,
        releaseNotes: String? = nil,
        releaseNotesState: ReleaseNotesState? = nil
    ) {
        snapshot = AppUpdateSnapshot(
            currentVersion: snapshot.currentVersion,
            phase: phase,
            releaseNotes: releaseNotes ?? snapshot.releaseNotes,
            releaseNotesState: releaseNotesState ?? snapshot.releaseNotesState,
            isBadgeDismissed: store.quietUntil.map { $0 > now() } ?? false,
            preferences: snapshot.preferences
        )
    }

    private var readyRelease: DesktopReleaseSummary? {
        switch snapshot.phase {
        case let .readyToInstall(release, _, _):
            return release
        case let .failed(failure) where failure.stage == .install:
            return failure.release
        default:
            return nil
        }
    }

    private var availableRelease: DesktopReleaseSummary? {
        switch snapshot.phase {
        case let .available(release, _): return release
        case let .failed(failure) where failure.stage == .download: return failure.release ?? currentRelease
        default: return nil
        }
    }

    private var releaseFromPhase: DesktopReleaseSummary? {
        switch snapshot.phase {
        case let .available(release, _), let .preparing(release, _), let .readyToInstall(release, _, _): return release
        case let .failed(failure): return failure.release
        default: return nil
        }
    }

    private func isManualOnly(_ installability: Installability) -> Bool {
        if case .manualOnly = installability { return true }
        return false
    }

    private func verifyChecksum(archiveURL: URL, release: DesktopReleaseSummary) async throws {
        guard let checksumURL = release.checksumURL else {
            throw AppUpdatePreparationError.checksumUnavailable
        }
        let data = try await checksumLoader(checksumURL)
        guard let text = String(data: data, encoding: .utf8) else {
            throw AppUpdatePreparationError.checksumUnavailable
        }
        let expectedFileName = release.archiveURL?.lastPathComponent ?? archiveURL.lastPathComponent
        let expected = text.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 2 else { return nil }
            let rawName = parts[1]
                .trimmingCharacters(in: CharacterSet.whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "*"))
            guard rawName == expectedFileName else { return nil }
            return String(parts[0])
        }.first
        guard let expected else { throw AppUpdatePreparationError.checksumUnavailable }

        let actual = try await Task.detached(priority: .utility) {
            let handle = try FileHandle(forReadingFrom: archiveURL)
            defer { try? handle.close() }
            var hasher = SHA256()
            while true {
                let chunk = try handle.read(upToCount: 1024 * 1024) ?? Data()
                if chunk.isEmpty { break }
                hasher.update(data: chunk)
            }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
        guard actual.caseInsensitiveCompare(expected) == .orderedSame else {
            throw AppUpdatePreparationError.checksumMismatch
        }
    }

    private func isNewer(_ candidate: String, than current: String) -> Bool {
        versionComparison(candidate, current) == .orderedDescending
    }

    private func versionComparison(_ candidate: String, _ current: String) -> ComparisonResult {
        guard let candidate = Version(candidate), let current = Version(current) else {
            switch candidate.localizedStandardCompare(current) {
            case .orderedAscending: return .orderedAscending
            case .orderedDescending: return .orderedDescending
            case .orderedSame: return .orderedSame
            }
        }
        if candidate < current { return .orderedAscending }
        if candidate > current { return .orderedDescending }
        return .orderedSame
    }
}

private extension String {
    var isSourceBuild: Bool {
        let lowercased = lowercased()
        return lowercased.contains("dev") || Version(self) == nil
    }
}

struct UpdaterSemVer: Comparable, Sendable {
    let components: [Int]
    let prerelease: [String]

    init?(_ raw: String) {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("v") || value.hasPrefix("V") { value.removeFirst() }
        if let plusIndex = value.firstIndex(of: "+") {
            value = String(value[..<plusIndex])
        }
        let split = value.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let values = split[0].split(separator: ".")
        guard values.count >= 2, values.allSatisfy({ Int($0) != nil }) else { return nil }
        self.components = values.map { Int($0)! } + Array(repeating: 0, count: max(0, 3 - values.count))
        self.prerelease = split.count == 2 ? split[1].split(separator: ".").map(String.init) : []
    }

    static func < (lhs: UpdaterSemVer, rhs: UpdaterSemVer) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for index in 0..<count {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right { return left < right }
        }
        if lhs.prerelease.isEmpty != rhs.prerelease.isEmpty { return !lhs.prerelease.isEmpty }
        for (left, right) in zip(lhs.prerelease, rhs.prerelease) where left != right {
            switch (Int(left), Int(right)) {
            case let (l?, r?): return l < r
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return left < right
            }
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }
}

private typealias Version = UpdaterSemVer
