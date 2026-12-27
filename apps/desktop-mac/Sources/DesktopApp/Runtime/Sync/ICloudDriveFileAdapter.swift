import CryptoKit
import Foundation

/// A separate actor keeps synchronous file coordination off the main actor.
/// Only the two app-owned directories may be created under an existing CloudDocs root.
actor ICloudDriveFileAdapter: ICloudDriveStorageAdapter {
    private enum BundleError: Error {
        case invalidPath(String)
        case pendingDownload
    }

    private struct ManifestVersion: Decodable {
        let schemaVersion: Int
    }

    private static func version(_ data: Data) throws -> Int {
        let version = try JSONDecoder().decode(ManifestVersion.self, from: data).schemaVersion
        guard version == 1 || version == 2 else { throw ICloudDriveAdapterError.unsupportedSchema(version) }
        return version
    }

    static let groupsRelativePath = "virtual-groups.json"
    static let manifestMetaRelativePath = "manifest-meta.json"

    private let root: URL
    private let drive: URL?
    private let hasUbiquityIdentity: @Sendable () -> Bool
    private let requestDownload: @Sendable (URL) throws -> Void
    private let onWriteOperation: (@Sendable (String) -> Void)?
    private let manager = FileManager.default

    init(
        rootURL: URL? = nil,
        hasUbiquityIdentity: @escaping @Sendable () -> Bool = { FileManager.default.ubiquityIdentityToken != nil },
        requestDownload: @escaping @Sendable (URL) throws -> Void = {
            try FileManager.default.startDownloadingUbiquitousItem(at: $0)
        },
        onWriteOperation: (@Sendable (String) -> Void)? = nil
    ) {
        let cloudDocs = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        drive = rootURL == nil ? cloudDocs : nil
        root = rootURL ?? cloudDocs.appendingPathComponent("SkillFlow/sync-v1", isDirectory: true)
        self.hasUbiquityIdentity = hasUbiquityIdentity
        self.requestDownload = requestDownload
        self.onWriteOperation = onWriteOperation
    }

    static func remoteToken(for manifestMetaData: Data?) -> String? {
        guard let manifestMetaData else { return nil }
        let digest = SHA256.hash(data: manifestMetaData)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func checkAvailability() -> Result<URL, ICloudUnavailableReason> {
        guard hasUbiquityIdentity() else { return .failure(.iCloudDriveDisabled) }
        do {
            if let drive {
                try coordinate(drive, .metadata) { url in
                    try requireDirectory(url)
                }
                try ensureDirectory(root.deletingLastPathComponent())
                try ensureDirectory(root)
            }
            try coordinate(root, .metadata) { url in
                try requireDirectory(url)
                guard manager.isReadableFile(atPath: url.path), manager.isWritableFile(atPath: url.path) else {
                    throw ICloudUnavailableReason.permissionDenied
                }
            }
            return .success(root)
        } catch {
            return .failure(Self.unavailability(error) ?? .directoryUnreachable)
        }
    }

    func readBundle() throws -> ICloudRemoteBundleReadResult {
        if case .failure(let reason) = checkAvailability() { return .unavailable(reason: reason) }
        do {
            let index = try inventory()
            guard index.pending.isEmpty else { return .incomplete(pendingFiles: index.pending) }
            var files: [String: Data] = [:]
            for path in index.paths {
                let data: Data? = try coordinate(root.appendingPathComponent(path, isDirectory: false), .read) { url in
                    try validateParents(of: url)
                    guard try itemType(url) == .typeRegular else { throw BundleError.invalidPath(path) }
                    guard try isDownloaded(url) else { return nil }
                    return try Data(contentsOf: url)
                }
                guard let data else { return .incomplete(pendingFiles: [path]) }
                files[path] = data
            }
            if files.isEmpty {
                return .empty
            }
            guard let meta = files[Self.manifestMetaRelativePath] else {
                return .incomplete(pendingFiles: [Self.manifestMetaRelativePath])
            }
            let version = try Self.version(meta)
            if version == 2, files[Self.groupsRelativePath] == nil {
                return .incomplete(pendingFiles: [Self.groupsRelativePath])
            }
            if version == 1, files[Self.groupsRelativePath] != nil {
                throw ICloudDriveAdapterError.incompleteBundle
            }
            return .ready(
                files: files,
                remoteToken: Self.remoteToken(for: files[Self.manifestMetaRelativePath])
            )
        } catch {
            if let reason = Self.unavailability(error) { return .unavailable(reason: reason) }
            throw error
        }
    }

    func writeBundle(
        files: [String: Data],
        deletedRelativePaths: [String],
        expectedRemoteToken: String?
    ) throws {
        let deletions = Set(deletedRelativePaths)
        for path in Set(files.keys).union(deletions) {
            try Self.validate(path)
            guard files[path] == nil || !deletions.contains(path) else { throw BundleError.invalidPath(path) }
        }
        _ = try checkAvailability().get()
        // Recheck before writing in case iCloud evicted an item during reconciliation.
        let index = try inventory()
        guard index.pending.isEmpty else { throw BundleError.pendingDownload }

        let manifestMetaURL = root.appendingPathComponent(Self.manifestMetaRelativePath, isDirectory: false)
        // Optimistic concurrency pre-check before mutating any entity files.
        try coordinate(manifestMetaURL, .read) { target in
            let current = try readCurrentManifest(at: target)
            let currentToken = Self.remoteToken(for: current)
            guard currentToken == expectedRemoteToken else {
                throw ICloudDriveAdapterError.remoteConflict
            }
            if let current { _ = try Self.version(current) }
            // The coordinator supplies only changed files. Check the resulting directory before mutation.
            let remaining = Set(index.paths).union(files.keys).subtracting(deletions)
            if !remaining.isEmpty {
                guard remaining.contains(Self.manifestMetaRelativePath),
                      let meta = files[Self.manifestMetaRelativePath] ?? current,
                      try Self.version(meta) == 2, remaining.contains(Self.groupsRelativePath) else {
                    throw ICloudDriveAdapterError.incompleteBundle
                }
            }
        }

        for folder in ["sources", "bindings"] where files.keys.contains(where: { $0.hasPrefix(folder + "/") }) {
            try ensureDirectory(root.appendingPathComponent(folder, isDirectory: true))
        }

        // Write entity files first so manifest-meta.json never points to missing entities.
        let entityFiles = files
            .filter { $0.key != Self.manifestMetaRelativePath }
            .sorted(by: { $0.key < $1.key })
        for (path, data) in entityFiles {
            let url = root.appendingPathComponent(path, isDirectory: false)
            try coordinate(url, .write(.forReplacing)) { target in
                try validateTarget(target)
                // Foundation stages a sibling temporary file and atomically replaces the destination.
                try data.write(to: target, options: .atomic)
                try resolveDuplicateConflicts(at: target, data: data)
                onWriteOperation?(path)
            }
        }

        // Remove deleted entity files before committing manifest-meta.json.
        let entityDeletions = deletions
            .intersection(index.paths)
            .filter { $0 != Self.manifestMetaRelativePath }
            .sorted()
        for path in entityDeletions {
            try coordinate(root.appendingPathComponent(path, isDirectory: false), .write(.forDeleting)) { target in
                guard try validateTarget(target) else { return }
                try manager.removeItem(at: target)
                onWriteOperation?("delete:\(path)")
            }
        }

        // Verify optimistic concurrency and commit manifest-meta.json LAST via atomic replace.
        try coordinate(manifestMetaURL, .write(.forReplacing)) { target in
            let current = try readCurrentManifest(at: target)
            let currentToken = Self.remoteToken(for: current)
            guard currentToken == expectedRemoteToken else {
                throw ICloudDriveAdapterError.remoteConflict
            }
            if let manifestData = files[Self.manifestMetaRelativePath] {
                try validateTarget(target)
                try manifestData.write(to: target, options: .atomic)
                try resolveDuplicateConflicts(at: target, data: manifestData)
                onWriteOperation?(Self.manifestMetaRelativePath)
            } else if deletions.contains(Self.manifestMetaRelativePath) {
                guard try validateTarget(target) else { return }
                try manager.removeItem(at: target)
                onWriteOperation?("delete:\(Self.manifestMetaRelativePath)")
            }
        }
    }

    private func readCurrentManifest(at url: URL) throws -> Data? {
        try validateParents(of: url)
        let parent = url.deletingLastPathComponent()
        for name in [".\(url.lastPathComponent).icloud", "\(url.lastPathComponent).icloud"] {
            if try itemType(parent.appendingPathComponent(name, isDirectory: false)) != nil {
                throw BundleError.pendingDownload
            }
        }
        guard let type = try itemType(url) else { return nil }
        guard type == .typeRegular else { throw BundleError.invalidPath(url.lastPathComponent) }
        guard try isDownloaded(url) else { throw BundleError.pendingDownload }
        return try Data(contentsOf: url)
    }

    private func inventory() throws -> (paths: [String], pending: [String]) {
        try coordinate(root, .metadata) { directory in
            try validateRoot()
            var paths: [String] = []
            var pending: [String] = []
            func scan(_ folder: URL, prefix: String) throws {
                for url in try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                    let name = url.lastPathComponent
                    let type = try itemType(url)
                    if type == .typeDirectory, prefix.isEmpty, ["sources", "bindings"].contains(name) {
                        try scan(url, prefix: name + "/")
                        continue
                    }
                    guard type == .typeRegular else { throw BundleError.invalidPath(prefix + name) }
                    if name.hasSuffix(".icloud") {
                        var original = String(name.dropLast(".icloud".count))
                        if original.hasPrefix(".") { original.removeFirst() }
                        let path = prefix + original
                        try Self.validate(path)
                        let target = folder.appendingPathComponent(original, isDirectory: false)
                        if let type = try itemType(target), type != .typeRegular { throw BundleError.invalidPath(path) }
                        // An unsuccessful download request still means the item is pending.
                        try? requestDownload(target)
                        pending.append(path)
                    } else {
                        let path = prefix + name
                        try Self.validate(path)
                        if try isDownloaded(url) { paths.append(path) } else { pending.append(path) }
                    }
                }
            }
            try scan(directory, prefix: "")
            return (paths, pending.sorted())
        }
    }

    private func isDownloaded(_ url: URL) throws -> Bool {
        let values = try url.resourceValues(forKeys: [
            .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .ubiquitousItemIsDownloadingKey
        ])
        guard values.isUbiquitousItem == true else { return true }
        let status = values.ubiquitousItemDownloadingStatus
        if values.ubiquitousItemIsDownloading == true || (status != .current && status != .downloaded) {
            try? requestDownload(url)
            return false
        }
        return true
    }

    private static func validate(_ path: String) throws {
        if [manifestMetaRelativePath, groupsRelativePath, "tombstones.json", "preferences.json"].contains(path) { return }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == "sources" || parts[0] == "bindings",
              parts[1].hasSuffix(".json"), !parts[1].hasPrefix("."),
              !path.contains(".."), !path.contains("\\"), !path.contains("\0") else {
            throw BundleError.invalidPath(path)
        }
    }

    private func itemType(_ url: URL) throws -> FileAttributeType? {
        do {
            return try manager.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    private func requireDirectory(_ url: URL) throws {
        guard try itemType(url) == .typeDirectory else { throw ICloudUnavailableReason.directoryUnreachable }
    }

    private func ensureDirectory(_ url: URL) throws {
        let exists = try coordinate(url, .metadata) { directory in
            guard let type = try itemType(directory) else { return false }
            guard type == .typeDirectory else { throw ICloudUnavailableReason.directoryUnreachable }
            return true
        }
        guard !exists else { return }
        try coordinate(url, .write([])) { directory in
            try requireDirectory(directory.deletingLastPathComponent())
            if try itemType(directory) == nil {
                try manager.createDirectory(at: directory, withIntermediateDirectories: false)
            }
            try requireDirectory(directory)
        }
    }

    private func validateRoot() throws {
        if let drive {
            try requireDirectory(drive)
            try requireDirectory(root.deletingLastPathComponent())
        }
        try requireDirectory(root)
    }

    private func validateParents(of url: URL) throws {
        try validateRoot()
        let parent = url.deletingLastPathComponent()
        if parent.path != root.path { try requireDirectory(parent) }
    }

    @discardableResult
    private func validateTarget(_ url: URL) throws -> Bool {
        try validateParents(of: url)
        let parent = url.deletingLastPathComponent()
        for name in [".\(url.lastPathComponent).icloud", "\(url.lastPathComponent).icloud"] {
            if try itemType(parent.appendingPathComponent(name, isDirectory: false)) != nil {
                throw BundleError.pendingDownload
            }
        }
        guard let type = try itemType(url) else { return false }
        guard type == .typeRegular else { throw BundleError.invalidPath(url.lastPathComponent) }
        guard try isDownloaded(url) else { throw BundleError.pendingDownload }
        return true
    }

    private func resolveDuplicateConflicts(at url: URL, data: Data) throws {
        // Never discard a different edit from another Mac or unrelated version history.
        for version in NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? [] where version.hasLocalContents {
            let duplicate = try coordinate(version.url, .read) { try Data(contentsOf: $0) == data }
            if duplicate {
                version.isResolved = true
                try version.remove()
            }
        }
    }

    private enum Access {
        case metadata, read, write(NSFileCoordinator.WritingOptions)
    }

    private func coordinate<T>(_ url: URL, _ access: Access, _ body: (URL) throws -> T) throws -> T {
        let coordinator = NSFileCoordinator()
        var error: NSError?
        var result: Result<T, Error>?
        func perform(_ location: URL) {
            result = Result {
                guard location.standardizedFileURL.path == url.standardizedFileURL.path else {
                    throw BundleError.invalidPath(location.path)
                }
                return try body(location)
            }
        }
        switch access {
        case .metadata, .read:
            var options: NSFileCoordinator.ReadingOptions = []
            if case .metadata = access { options = .immediatelyAvailableMetadataOnly }
            coordinator.coordinate(readingItemAt: url, options: options, error: &error, byAccessor: perform)
        case .write(let options):
            coordinator.coordinate(writingItemAt: url, options: options, error: &error, byAccessor: perform)
        }
        if let error { throw error }
        guard let result else { throw ICloudUnavailableReason.directoryUnreachable }
        return try result.get()
    }

    private static func unavailability(_ error: Error) -> ICloudUnavailableReason? {
        switch error {
        case let reason as ICloudUnavailableReason: return reason
        case CocoaError.fileReadNoPermission, CocoaError.fileWriteNoPermission: return .permissionDenied
        case CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile: return .directoryUnreachable
        default: return nil
        }
    }
}
