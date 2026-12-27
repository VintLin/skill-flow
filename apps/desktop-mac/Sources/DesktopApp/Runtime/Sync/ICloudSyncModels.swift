import Foundation

enum ICloudSyncStatus: Sendable, Equatable, Codable {
    case disabled
    case idle(lastSyncedAt: Date?)
    case syncing
    case synced(at: Date)
    case unavailable(reason: ICloudUnavailableReason)
    case failed(message: String)
}

enum ICloudUnavailableReason: String, Error, Sendable, Equatable, Codable {
    case iCloudDriveDisabled
    case directoryUnreachable
    case permissionDenied
}

enum ICloudDriveAdapterError: Error, LocalizedError, Sendable, Equatable {
    case remoteConflict
    case unsupportedSchema(Int)
    case incompleteBundle

    var errorDescription: String? {
        switch self {
        case .unsupportedSchema(let version):
            return "Unsupported iCloud sync schema version \(version)."
        case .incompleteBundle:
            return "Incomplete iCloud sync bundle."
        case .remoteConflict:
            return "iCloud sync bundle changed remotely."
        }
    }
}

enum ICloudRemoteBundleReadResult: Sendable, Equatable, Codable {
    case empty
    case incomplete(pendingFiles: [String])
    case ready(files: [String: Data], remoteToken: String?)
    case unavailable(reason: ICloudUnavailableReason)
}

protocol ICloudDriveStorageAdapter: Sendable {
    func checkAvailability() async -> Result<URL, ICloudUnavailableReason>
    func readBundle() async throws -> ICloudRemoteBundleReadResult
    func writeBundle(
        files: [String: Data],
        deletedRelativePaths: [String],
        expectedRemoteToken: String?
    ) async throws
}

extension ICloudDriveStorageAdapter {
    func writeBundle(files: [String: Data], deletedRelativePaths: [String]) async throws {
        try await writeBundle(
            files: files,
            deletedRelativePaths: deletedRelativePaths,
            expectedRemoteToken: nil
        )
    }
}

struct PortableSyncSnapshotPayload: Sendable, Equatable, Codable {
    let contentDigest: String
    let revision: Int
    let files: [String: Data]
}

struct PortableSyncReconcileOutcome: Sendable, Equatable, Codable {
    let changed: Bool
    let mergedContentDigest: String
    let revision: Int
    let mergedFiles: [String: Data]
    let deletedRelativePaths: [String]
    let summary: String
}

protocol PortableSyncBridgeGateway: Sendable {
    func exportPortableState() async throws -> PortableSyncSnapshotPayload
    func confirmSyncCommit(expectedDigest: String, revision: Int) async throws
    func reconcileRemoteBundle(files: [String: Data]) async throws -> PortableSyncReconcileOutcome
}
