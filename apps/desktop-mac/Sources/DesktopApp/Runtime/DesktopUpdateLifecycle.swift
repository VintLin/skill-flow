import AppKit
import CryptoKit
import Foundation

struct DesktopPreparedUpdate: Equatable {
    let version: String
    let archiveURL: URL
    let stagedAppURL: URL
}

struct DesktopUpdateProgress: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case downloading
        case downloaded
        case verifying
    }

    let fraction: Double
    let receivedBytes: Int64
    let totalBytes: Int64
    let speedBytesPerSecond: Double
    let phase: Phase

    init(
        fraction: Double,
        receivedBytes: Int64,
        totalBytes: Int64,
        speedBytesPerSecond: Double,
        phase: Phase = .downloading
    ) {
        self.fraction = fraction
        self.receivedBytes = receivedBytes
        self.totalBytes = totalBytes
        self.speedBytesPerSecond = speedBytesPerSecond
        self.phase = phase
    }
}

enum DesktopUpdateLifecycleError: LocalizedError, Equatable {
    case archiveUnavailable
    case checksumUnavailable
    case checksumMismatch
    case invalidArchive
    case invalidVersion
    case invalidBundleIdentifier
    case invalidCodeSignature
    case currentAppNotWritable
    case replacementFailed

    var errorDescription: String? {
        switch self {
        case .archiveUnavailable:
            return "The update archive is unavailable."
        case .checksumUnavailable:
            return "The release checksum is unavailable."
        case .checksumMismatch:
            return "The downloaded update failed checksum verification."
        case .invalidArchive:
            return "The downloaded update does not contain a valid app bundle."
        case .invalidVersion:
            return "The downloaded app has an unexpected version."
        case .invalidBundleIdentifier:
            return "The downloaded app has an unexpected identity."
        case .invalidCodeSignature:
            return "The downloaded app has an invalid code signature."
        case .currentAppNotWritable:
            return "Skill Flow is running from a location that cannot be updated automatically."
        case .replacementFailed:
            return "Skill Flow could not replace the current app."
        }
    }
}

struct DesktopUpdateInstaller {
    static func prepare(
        release: DesktopReleaseInfo,
        session: URLSession = .shared,
        workspace: URL? = nil,
        progress: @Sendable @escaping (DesktopUpdateProgress) -> Void = { _ in }
    ) async throws -> DesktopPreparedUpdate {
        guard let archiveURL = release.archiveURL else {
            throw DesktopUpdateLifecycleError.archiveUnavailable
        }

        let workspaceURL = workspace ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("skill-flow-update", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceURL, withIntermediateDirectories: true)

        let archivePath = workspaceURL.appendingPathComponent(archiveURL.lastPathComponent)
        let archiveData = try await downloadData(from: archiveURL, session: session, progress: progress)
        try archiveData.write(to: archivePath, options: .atomic)
        let totalArchiveBytes = Int64(archiveData.count)
        progress(DesktopUpdateProgress(
            fraction: 1,
            receivedBytes: totalArchiveBytes,
            totalBytes: totalArchiveBytes,
            speedBytesPerSecond: 0,
            phase: .downloaded
        ))

        guard let checksumURL = release.checksumURL else {
            throw DesktopUpdateLifecycleError.checksumUnavailable
        }
        progress(DesktopUpdateProgress(
            fraction: 1,
            receivedBytes: totalArchiveBytes,
            totalBytes: totalArchiveBytes,
            speedBytesPerSecond: 0,
            phase: .verifying
        ))
        let (checksumData, checksumResponse) = try await session.data(from: checksumURL)
        guard let response = checksumResponse as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw DesktopUpdateLifecycleError.checksumUnavailable
        }
        let expectedChecksum = try checksum(for: archiveURL.lastPathComponent, in: checksumData)
        let actualChecksum = SHA256.hash(data: archiveData).map { String(format: "%02x", $0) }.joined()
        guard expectedChecksum.caseInsensitiveCompare(actualChecksum) == .orderedSame else {
            throw DesktopUpdateLifecycleError.checksumMismatch
        }

        let extractionURL = workspaceURL.appendingPathComponent("extracted", isDirectory: true)
        try? FileManager.default.removeItem(at: extractionURL)
        try FileManager.default.createDirectory(at: extractionURL, withIntermediateDirectories: true)
        try run("/usr/bin/ditto", arguments: ["-x", "-k", archivePath.path, extractionURL.path])

        guard let stagedAppURL = try FileManager.default.contentsOfDirectory(
            at: extractionURL,
            includingPropertiesForKeys: [.isDirectoryKey]
        ).first(where: { $0.pathExtension == "app" }) else {
            throw DesktopUpdateLifecycleError.invalidArchive
        }

        try verify(
            stagedAppURL: stagedAppURL,
            expectedVersion: release.version,
            expectedArchitecture: currentArchitectureAssetToken()
        )
        return DesktopPreparedUpdate(version: release.version, archiveURL: archivePath, stagedAppURL: stagedAppURL)
    }

    static func verifyPreparedUpdate(_ update: DesktopPreparedUpdate) throws {
        try verify(
            stagedAppURL: update.stagedAppURL,
            expectedVersion: update.version,
            expectedArchitecture: currentArchitectureAssetToken()
        )
    }

    static func install(
        preparedUpdate: DesktopPreparedUpdate,
        currentAppURL: URL = Bundle.main.bundleURL,
        fileManager: FileManager = .default,
        relaunch: ((URL) -> Void)? = nil
    ) throws {
        guard canReplaceApp(at: currentAppURL, fileManager: fileManager) else {
            throw DesktopUpdateLifecycleError.currentAppNotWritable
        }

        let backupURL = currentAppURL.deletingLastPathComponent()
            .appendingPathComponent(".Skill Flow.app.update-backup", isDirectory: true)
        do {
            try? fileManager.removeItem(at: backupURL)
            try fileManager.moveItem(at: currentAppURL, to: backupURL)
            try fileManager.moveItem(at: preparedUpdate.stagedAppURL, to: currentAppURL)
            if let relaunch {
                relaunch(currentAppURL)
            } else {
                try launchRelaunchHelper(for: currentAppURL, backupURL: backupURL)
                DispatchQueue.main.async {
                    for window in NSApp.windows {
                        if let sheet = window.attachedSheet {
                            window.endSheet(sheet)
                        }
                    }
                    NSApp.terminate(nil)
                }
            }
        } catch {
            restoreBackupIfPresent(for: currentAppURL, fileManager: fileManager)
            throw DesktopUpdateLifecycleError.replacementFailed
        }
    }

    static func relaunchHelperArguments(
        pid: Int32,
        appURL: URL,
        backupURL: URL
    ) -> [String] {
        let script = """
        pid="$1"
        app_path="$2"
        backup_path="$3"
        i=0
        while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 300 ]; do
          i=$((i + 1))
          sleep 0.1
        done
        if kill -0 "$pid" 2>/dev/null; then
          exit 0
        fi
        if ! /usr/bin/open -n "$app_path"; then
          if [ -d "$backup_path" ]; then
            rm -rf "$app_path"
            mv "$backup_path" "$app_path"
            /usr/bin/open -n "$app_path" >/dev/null 2>&1 || true
          fi
        fi
        """
        return ["-c", script, "skillflow-relaunch", "\(pid)", appURL.path, backupURL.path]
    }

    private static func launchRelaunchHelper(for currentAppURL: URL, backupURL: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = relaunchHelperArguments(
            pid: ProcessInfo.processInfo.processIdentifier,
            appURL: currentAppURL,
            backupURL: backupURL
        )
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    static func canReplaceApp(at appURL: URL, fileManager: FileManager = .default) -> Bool {
        guard appURL.pathExtension == "app",
              fileManager.fileExists(atPath: appURL.path) else {
            return false
        }
        let parentURL = appURL.deletingLastPathComponent()
        return fileManager.isWritableFile(atPath: parentURL.path)
    }

    static func cleanupBackupIfPresent(
        for currentAppURL: URL = Bundle.main.bundleURL,
        fileManager: FileManager = .default
    ) {
        let backupURL = currentAppURL.deletingLastPathComponent()
            .appendingPathComponent(".Skill Flow.app.update-backup", isDirectory: true)
        try? fileManager.removeItem(at: backupURL)
    }

    static func restoreBackupIfPresent(
        for currentAppURL: URL = Bundle.main.bundleURL,
        fileManager: FileManager = .default
    ) {
        let backupURL = currentAppURL.deletingLastPathComponent()
            .appendingPathComponent(".Skill Flow.app.update-backup", isDirectory: true)
        guard fileManager.fileExists(atPath: backupURL.path) else { return }
        try? fileManager.removeItem(at: currentAppURL)
        try? fileManager.moveItem(at: backupURL, to: currentAppURL)
    }

    static func install(
        from installerURL: URL,
        session: URLSession = .shared,
        downloadsDirectory: URL? = nil,
        opener: @escaping @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }
    ) async throws {
        let (temporaryURL, response) = try await session.download(from: installerURL)
        guard let httpResponse = response as? HTTPURLResponse, (200..<300).contains(httpResponse.statusCode) else {
            throw DesktopUpdateInstallError.invalidResponse
        }

        let destinationDirectory = downloadsDirectory
            ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        let filename = installerURL.lastPathComponent.isEmpty ? "Skill-Flow.dmg" : installerURL.lastPathComponent
        let destinationURL = destinationDirectory.appendingPathComponent(filename)
        try FileManager.default.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }
        try FileManager.default.moveItem(at: temporaryURL, to: destinationURL)

        let opened = await MainActor.run {
            opener(destinationURL)
        }
        guard opened else {
            throw DesktopUpdateInstallError.openFailed
        }
    }

    private static func downloadData(
        from url: URL,
        session: URLSession,
        progress: @Sendable @escaping (DesktopUpdateProgress) -> Void
    ) async throws -> Data {
        let (bytes, response) = try await session.bytes(from: url)
        guard let httpResponse = response as? HTTPURLResponse, (200..<300).contains(httpResponse.statusCode) else {
            throw DesktopUpdateLifecycleError.archiveUnavailable
        }
        let expectedLength = httpResponse.expectedContentLength
        var receivedLength: Int64 = 0
        var data = Data()
        if expectedLength > 0, expectedLength < 512 * 1024 * 1024 {
            data.reserveCapacity(Int(expectedLength))
        }
        let startedAt = Date()
        var lastReportedBytes: Int64 = 0
        var lastReportedAt = startedAt
        for try await byte in bytes {
            data.append(byte)
            receivedLength += 1
            let now = Date()
            if receivedLength - lastReportedBytes >= 65_536 || now.timeIntervalSince(lastReportedAt) >= 0.05 {
                let elapsed = max(now.timeIntervalSince(startedAt), 0.001)
                let fraction = expectedLength > 0 ? Double(receivedLength) / Double(expectedLength) : 0
                progress(DesktopUpdateProgress(
                    fraction: fraction,
                    receivedBytes: receivedLength,
                    totalBytes: expectedLength,
                    speedBytesPerSecond: Double(receivedLength) / elapsed
                ))
                lastReportedBytes = receivedLength
                lastReportedAt = now
            }
        }
        progress(DesktopUpdateProgress(
            fraction: 1,
            receivedBytes: receivedLength,
            totalBytes: expectedLength,
            speedBytesPerSecond: Double(receivedLength) / max(Date().timeIntervalSince(startedAt), 0.001)
        ))
        return data
    }

    private static func checksum(for filename: String, in data: Data) throws -> String {
        guard let text = String(data: data, encoding: .utf8) else {
            throw DesktopUpdateLifecycleError.checksumUnavailable
        }
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if parts.count >= 2, parts[1] == filename {
                return String(parts[0])
            }
        }
        throw DesktopUpdateLifecycleError.checksumUnavailable
    }

    private static func verify(
        stagedAppURL: URL,
        expectedVersion: String,
        expectedArchitecture: String
    ) throws {
        let infoURL = stagedAppURL.appendingPathComponent("Contents/Info.plist")
        guard let info = NSDictionary(contentsOf: infoURL) as? [String: Any] else {
            throw DesktopUpdateLifecycleError.invalidArchive
        }
        guard let version = info["CFBundleShortVersionString"] as? String,
              version == expectedVersion else {
            throw DesktopUpdateLifecycleError.invalidVersion
        }
        guard let bundleIdentifier = info["CFBundleIdentifier"] as? String else {
            throw DesktopUpdateLifecycleError.invalidBundleIdentifier
        }
        let acceptedBundleIdentifiers = [
            "com.skillflow.desktop.\(expectedArchitecture)",
            "com.skillflow.desktop.universal",
            "com.skillflow.desktop.dev.\(expectedArchitecture)",
            "com.skillflow.desktop.dev.universal"
        ]
        guard acceptedBundleIdentifiers.contains(bundleIdentifier) else {
            throw DesktopUpdateLifecycleError.invalidBundleIdentifier
        }
        do {
            try run("/usr/bin/codesign", arguments: ["--verify", "--deep", "--strict", stagedAppURL.path])
            let designatedRequirement = try runOutput("/usr/bin/codesign", arguments: ["-dr", "-", stagedAppURL.path])
            guard designatedRequirement.contains("identifier \"\(bundleIdentifier)\"") else {
                throw DesktopUpdateLifecycleError.invalidCodeSignature
            }
            let architectures = try runOutput("/usr/bin/lipo", arguments: ["-archs", stagedAppURL.appendingPathComponent("Contents/MacOS/SkillFlowDesktop").path])
            guard supportsArchitecture(architectures, expected: expectedArchitecture) else {
                throw DesktopUpdateLifecycleError.invalidCodeSignature
            }
        } catch {
            if let error = error as? DesktopUpdateLifecycleError {
                throw error
            }
            throw DesktopUpdateLifecycleError.invalidCodeSignature
        }
    }

    private static func run(_ executable: String, arguments: [String]) throws {
        _ = try runOutput(executable, arguments: arguments)
    }

    private static func runOutput(_ executable: String, arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = outputPipe
        try process.run()
        // Drain combined output before waitUntilExit to avoid 64KB pipe buffer deadlocks.
        let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw DesktopUpdateLifecycleError.invalidArchive
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func supportsArchitecture(_ lipoOutput: String, expected: String) -> Bool {
        lipoOutput
            .split(whereSeparator: \.isWhitespace)
            .contains(Substring(expected))
    }

    private static func currentArchitectureAssetToken() -> String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "universal"
        #endif
    }
}

enum DesktopUpdateInstallError: LocalizedError, Equatable {
    case invalidResponse
    case openFailed

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Update installer download failed."
        case .openFailed:
            return "Unable to open the downloaded update installer."
        }
    }
}
