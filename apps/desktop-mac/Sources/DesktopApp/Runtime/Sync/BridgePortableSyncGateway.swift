import Foundation

struct BridgePortableSyncGateway: PortableSyncBridgeGateway {
    let client: BridgeClient

    init(client: BridgeClient = BridgeClient()) {
        self.client = client
    }

    func exportPortableState() async throws -> PortableSyncSnapshotPayload {
        let response = try await client.exportPortableSyncBundle()
        let bundle = try BridgePayloadDecoder.decode(PortableSyncExportPayload.self, from: response)
        return PortableSyncSnapshotPayload(
            contentDigest: bundle.contentDigest, revision: bundle.revision,
            files: bundle.files.mapValues { Data($0.utf8) }
        )
    }

    func confirmSyncCommit(expectedDigest: String, revision: Int) async throws {
        let response = try await client.confirmPortableSyncCommit(expectedDigest: expectedDigest, revision: revision)
        _ = try BridgePayloadDecoder.decode(PortableSyncStatusPayload.self, from: response)
    }

    func reconcileRemoteBundle(files: [String: Data]) async throws -> PortableSyncReconcileOutcome {
        let remoteFiles = try files.mapValues { bytes in
            guard let text = String(data: bytes, encoding: .utf8) else { throw BridgeClientError.invalidResponse }
            return text
        }
        let response = try await client.reconcilePortableSyncBundle(remoteFiles: remoteFiles)
        let outcome = try BridgePayloadDecoder.decode(PortableSyncReconcilePayload.self, from: response)
        return PortableSyncReconcileOutcome(
            changed: outcome.changed, mergedContentDigest: outcome.mergedContentDigest, revision: outcome.revision,
            mergedFiles: outcome.mergedFiles.mapValues { Data($0.utf8) },
            deletedRelativePaths: outcome.deletedRelativePaths, summary: outcome.summary
        )
    }
}
