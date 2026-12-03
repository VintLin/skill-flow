import Foundation

struct DesktopReleaseSummary: Equatable, Sendable, Codable {
    let version: String
    let releaseURL: URL
    let archiveURL: URL?
    let installerURL: URL?
    let checksumURL: URL?
    let publishedAt: Date?
    let notes: String
    let assetSize: Int64?

    init(
        version: String,
        releaseURL: URL,
        archiveURL: URL? = nil,
        installerURL: URL? = nil,
        checksumURL: URL? = nil,
        publishedAt: Date? = nil,
        notes: String = "",
        assetSize: Int64? = nil
    ) {
        self.version = version
        self.releaseURL = releaseURL
        self.archiveURL = archiveURL
        self.installerURL = installerURL
        self.checksumURL = checksumURL
        self.publishedAt = publishedAt
        self.notes = notes
        self.assetSize = assetSize
    }

    init(_ release: DesktopReleaseInfo) {
        self.init(
            version: release.version,
            releaseURL: release.releaseURL,
            archiveURL: release.archiveURL,
            installerURL: release.installerURL,
            checksumURL: release.checksumURL,
            publishedAt: release.publishedAt,
            notes: release.notes,
            assetSize: release.assetSize
        )
    }

    var releaseNotes: String { notes }
}

enum ReleaseNotesState: Equatable, Sendable, Codable {
    case unavailable
    case loading
    case available
}

enum Installability: Equatable, Sendable, Codable {
    case automatic
    case requiresAdmin
    case manualOnly(ManualReason)

    enum ManualReason: String, Equatable, Sendable, Codable {
        case translocated
        case readOnlyVolume
        case missingArchive
    }
}

enum PrepareStep: Equatable, Sendable, Codable {
    case downloading(receivedBytes: Int64, totalBytes: Int64?, speedBytesPerSecond: Double)
    case retrying(attempt: Int, maxAttempts: Int)
    case verifyingChecksum
    case unpacking
    case verifyingSignature

    var progressFraction: Double {
        switch self {
        case let .downloading(receivedBytes, totalBytes, _):
            guard let totalBytes, totalBytes > 0 else { return 0 }
            return min(max(Double(receivedBytes) / Double(totalBytes), 0), 1)
        case .retrying:
            return 0
        case .verifyingChecksum, .unpacking, .verifyingSignature:
            return 1
        }
    }
}

enum RestartGate: Equatable, Sendable, Codable {
    case ready
    case blockedByOperation
    case waitingForIdle
}

enum UpdateFailureStage: String, Equatable, Sendable, Codable {
    case check
    case download
    case install
}

enum UpdateFailureRecovery: Equatable, Sendable, Codable {
    case retryCheck
    case retryDownload
    case retryInstall
    case openReleasePage
}

struct UpdateFailure: Equatable, Sendable, Codable {
    let stage: UpdateFailureStage
    let recovery: UpdateFailureRecovery
    let detailMessage: String?
    let release: DesktopReleaseSummary?
    let isBackgroundCheck: Bool

    init(
        stage: UpdateFailureStage,
        recovery: UpdateFailureRecovery,
        detailMessage: String? = nil,
        release: DesktopReleaseSummary? = nil,
        isBackgroundCheck: Bool = false
    ) {
        self.stage = stage
        self.recovery = recovery
        self.detailMessage = detailMessage
        self.release = release
        self.isBackgroundCheck = isBackgroundCheck
    }
}

extension UpdateFailure {
    typealias Stage = UpdateFailureStage
    typealias Recovery = UpdateFailureRecovery
}

enum UpdatePhase: Equatable, Sendable, Codable {
    case idle
    case checking(retainedReady: DesktopReleaseSummary?)
    case sourceBuild
    case upToDate(checkedAt: Date)
    case newerLocalBuild(latestVersion: String, releaseURL: URL)
    case available(release: DesktopReleaseSummary, installability: Installability)
    case preparing(release: DesktopReleaseSummary, step: PrepareStep)
    case readyToInstall(release: DesktopReleaseSummary, installability: Installability, gate: RestartGate)
    case installing(version: String)
    case restarting(version: String)
    case failed(UpdateFailure)
}

struct UpdatePreferences: Equatable, Sendable, Codable {
    var autoCheck: Bool
    var autoDownload: Bool

    init(autoCheck: Bool = true, autoDownload: Bool = false) {
        self.autoCheck = autoCheck
        self.autoDownload = autoDownload
    }
}

enum UpdateCheckTrigger: Equatable, Sendable {
    case startup
    case settingsOpened
    case manual
}

enum UpdateInstallMode: Equatable, Sendable {
    case whenIdle
    case now
}

enum AppUpdatePreparationError: LocalizedError, Equatable {
    case checksumUnavailable
    case checksumMismatch

    var errorDescription: String? {
        switch self {
        case .checksumUnavailable:
            return "The release checksum is unavailable."
        case .checksumMismatch:
            return "The downloaded update failed checksum verification."
        }
    }
}

struct AppUpdateSnapshot: Equatable, Sendable {
    let currentVersion: String
    let phase: UpdatePhase
    let releaseNotes: String
    let releaseNotesState: ReleaseNotesState
    let isBadgeDismissed: Bool
    let preferences: UpdatePreferences
    let showsHeaderIndicator: Bool

    init(
        currentVersion: String,
        phase: UpdatePhase = .idle,
        releaseNotes: String = "",
        releaseNotesState: ReleaseNotesState = .unavailable,
        isBadgeDismissed: Bool = false,
        preferences: UpdatePreferences = .init(),
        showsHeaderIndicator: Bool? = nil
    ) {
        self.currentVersion = currentVersion
        self.phase = phase
        self.releaseNotes = releaseNotes
        self.releaseNotesState = releaseNotesState
        self.isBadgeDismissed = isBadgeDismissed
        self.preferences = preferences
        self.showsHeaderIndicator = showsHeaderIndicator ?? Self.defaultHeaderIndicator(for: phase, dismissed: isBadgeDismissed)
    }

    private static func defaultHeaderIndicator(for phase: UpdatePhase, dismissed: Bool) -> Bool {
        guard !dismissed else { return false }
        switch phase {
        case .available, .preparing, .readyToInstall, .installing, .restarting:
            return true
        case let .failed(failure):
            return !failure.isBackgroundCheck
        default:
            return false
        }
    }
}

extension AppUpdateSnapshot {
    typealias Phase = UpdatePhase
    typealias Failure = UpdateFailure
    typealias Installability = AppUpdateInstallability
    typealias PrepareStep = AppUpdatePrepareStep
    typealias RestartGate = AppUpdateRestartGate
}

extension AppUpdateSnapshot {
    var isActive: Bool {
        switch phase {
        case .available, .preparing, .readyToInstall, .installing, .restarting, .failed:
            return true
        default:
            return false
        }
    }

    var latestVersion: String? {
        switch phase {
        case let .available(release, _), let .preparing(release, _), let .readyToInstall(release, _, _):
            return release.version
        case let .newerLocalBuild(latestVersion, _):
            return latestVersion
        case let .failed(failure):
            return failure.release?.version
        default:
            return nil
        }
    }

    var releaseURL: URL? {
        switch phase {
        case let .newerLocalBuild(_, releaseURL):
            return releaseURL
        case let .available(release, _), let .preparing(release, _), let .readyToInstall(release, _, _):
            return release.releaseURL
        case let .failed(failure):
            return failure.release?.releaseURL
        default:
            return nil
        }
    }

    var failure: UpdateFailure? {
        guard case let .failed(failure) = phase else { return nil }
        return failure
    }

    var preparationStep: PrepareStep? {
        guard case let .preparing(_, step) = phase else { return nil }
        return step
    }

    var progressFraction: Double? {
        preparationStep?.progressFraction
    }
}

typealias Phase = UpdatePhase
typealias Failure = UpdateFailure
typealias FailureStage = UpdateFailureStage
typealias FailureRecovery = UpdateFailureRecovery
typealias AppUpdateInstallability = Installability
typealias AppUpdatePrepareStep = PrepareStep
typealias AppUpdateRestartGate = RestartGate

struct PendingUpdate: Equatable, Sendable, Codable {
    let release: DesktopReleaseSummary
    let archiveURL: URL?
    let stagedBundleURL: URL?

    init(release: DesktopReleaseSummary, archiveURL: URL? = nil, stagedBundleURL: URL? = nil) {
        self.release = release
        self.archiveURL = archiveURL
        self.stagedBundleURL = stagedBundleURL
    }
}

struct ArchiveDownloadProgress: Equatable, Sendable {
    let receivedBytes: Int64
    let totalBytes: Int64?
    let speedBytesPerSecond: Double
    let retryAttempt: Int?

    init(receivedBytes: Int64, totalBytes: Int64? = nil, speedBytesPerSecond: Double = 0, retryAttempt: Int? = nil) {
        self.receivedBytes = receivedBytes
        self.totalBytes = totalBytes
        self.speedBytesPerSecond = speedBytesPerSecond
        self.retryAttempt = retryAttempt
    }
}

protocol ReleaseFeedAdapter: Sendable {
    func fetchLatestRelease() async throws -> DesktopReleaseSummary
    func fetchReleaseHistory() async throws -> [DesktopReleaseSummary]
}

protocol ArchiveDownloadAdapter: Sendable {
    func download(
        from sourceURL: URL,
        to destinationURL: URL,
        expectedSize: Int64?,
        progress: @Sendable @escaping (ArchiveDownloadProgress) -> Void
    ) async throws
}

protocol BundlePlatformAdapter: Sendable {
    func assessInstallability(for bundleURL: URL) -> Installability
    func stagingDirectory(for bundleURL: URL) throws -> URL
    func prepare(
        archiveURL: URL,
        release: DesktopReleaseSummary,
        progress: @Sendable @escaping (PrepareStep) -> Void
    ) async throws -> URL
    func install(stagedBundleURL: URL, currentBundleURL: URL, installability: Installability) throws
    func relaunch(updatedBundleURL: URL) throws
    func installOnQuit(stagedBundleURL: URL, currentBundleURL: URL) throws -> Bool
    func cleanupStaleStaging() throws
}

protocol PreparedBundleVerifying: Sendable {
    func verifyPreparedBundle(bundleURL: URL, release: DesktopReleaseSummary) throws
}

protocol UpdateStoreAdapter: Sendable {
    var lastCheckedAt: Date? { get set }
    var pendingUpdate: PendingUpdate? { get set }
    var quietUntil: Date? { get set }
    var preferences: UpdatePreferences { get set }
}

enum BundlePlatformError: LocalizedError, Equatable {
    case userCanceled
    case invalidArchive
    case invalidVersion
    case invalidBundleIdentifier
    case invalidArchitecture
    case invalidCodeSignature
    case teamIdentifierMismatch
    case replacementFailed
    case relaunchFailed

    var errorDescription: String? {
        switch self {
        case .userCanceled: return "Administrator authorization was canceled."
        case .invalidArchive: return "The downloaded update does not contain a valid app bundle."
        case .invalidVersion: return "The downloaded app has an unexpected version."
        case .invalidBundleIdentifier: return "The downloaded app has an unexpected identity."
        case .invalidArchitecture: return "The downloaded app does not support this Mac."
        case .invalidCodeSignature: return "The downloaded app has an invalid code signature."
        case .teamIdentifierMismatch: return "The downloaded app is signed by a different team."
        case .replacementFailed: return "Skill Flow could not replace the current app."
        case .relaunchFailed: return "Skill Flow could not relaunch the updated app."
        }
    }
}
