import Foundation

#if canImport(Darwin)
import Darwin
#endif

final class MacOSBundlePlatformAdapter: BundlePlatformAdapter, @unchecked Sendable {
    typealias CommandRunner = @Sendable (String, [String]) throws -> String
    typealias AdministratorInstaller = @Sendable (URL, URL) throws -> Void

    private let fileManager: FileManager
    private let currentBundleURL: URL
    private let commandRunner: CommandRunner
    private let administratorInstaller: AdministratorInstaller?
    private let expectedBundleIdentifier: String?
    private let expectedTeamIdentifier: String?
    private let targetArchitecture: String
    private let cacheDirectory: URL
    private let readOnlyVolumeChecker: @Sendable (URL) -> Bool

    init(
        currentBundleURL: URL = Bundle.main.bundleURL,
        fileManager: FileManager = .default,
        cacheDirectory: URL? = nil,
        expectedBundleIdentifier: String? = nil,
        expectedTeamIdentifier: String? = nil,
        targetArchitecture: String? = nil,
        commandRunner: @escaping CommandRunner = MacOSBundlePlatformAdapter.runCommand,
        administratorInstaller: AdministratorInstaller? = nil,
        isReadOnlyVolume: (@Sendable (URL) -> Bool)? = nil
    ) {
        self.currentBundleURL = currentBundleURL
        self.fileManager = fileManager
        self.cacheDirectory = cacheDirectory
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/com.skillflow.desktop/update", isDirectory: true)
        self.expectedBundleIdentifier = expectedBundleIdentifier
        self.expectedTeamIdentifier = expectedTeamIdentifier
        self.targetArchitecture = targetArchitecture ?? Self.currentArchitecture()
        self.commandRunner = commandRunner
        self.administratorInstaller = administratorInstaller
        self.readOnlyVolumeChecker = isReadOnlyVolume ?? Self.statfsIsReadOnlyVolume
    }

    func assessInstallability(for bundleURL: URL) -> Installability {
        if bundleURL.path.contains("/AppTranslocation/") { return .manualOnly(.translocated) }
        if readOnlyVolumeChecker(bundleURL) { return .manualOnly(.readOnlyVolume) }
        let parent = bundleURL.deletingLastPathComponent()
        guard fileManager.isWritableFile(atPath: parent.path) else { return .requiresAdmin }
        if fileManager.fileExists(atPath: bundleURL.path), !fileManager.isWritableFile(atPath: bundleURL.path) {
            return .requiresAdmin
        }
        return .automatic
    }

    func stagingDirectory(for bundleURL: URL) throws -> URL {
        let base: URL
        switch assessInstallability(for: bundleURL) {
        case .automatic:
            base = bundleURL.deletingLastPathComponent().appendingPathComponent(".skillflow-update", isDirectory: true)
        case .requiresAdmin, .manualOnly:
            base = cacheDirectory
        }
        try fileManager.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    func prepare(
        archiveURL: URL,
        release: DesktopReleaseSummary,
        progress: @Sendable @escaping (PrepareStep) -> Void
    ) async throws -> URL {
        let staging = try stagingDirectory(for: currentBundleURL)
        let extraction = staging.appendingPathComponent("extracted", isDirectory: true)
        try? fileManager.removeItem(at: extraction)
        try fileManager.createDirectory(at: extraction, withIntermediateDirectories: true)
        progress(.unpacking)
        _ = try commandRunner("/usr/bin/ditto", ["-x", "-k", archiveURL.path, extraction.path])
        guard let appURL = try fileManager.contentsOfDirectory(at: extraction, includingPropertiesForKeys: [.isDirectoryKey])
            .first(where: { $0.pathExtension == "app" }) else {
            throw BundlePlatformError.invalidArchive
        }

        let payloadURL = staging.appendingPathComponent("payload", isDirectory: true)
        try? fileManager.removeItem(at: payloadURL)
        try fileManager.moveItem(at: appURL, to: payloadURL)
        _ = try? commandRunner("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", ["-u", payloadURL.path])
        progress(.verifyingSignature)
        try verify(bundleURL: payloadURL, expectedVersion: release.version)
        return payloadURL
    }

    func validateStagedBundle(_ bundleURL: URL, for currentBundleURL: URL, release: DesktopReleaseSummary) throws {
        if assessInstallability(for: currentBundleURL) == .automatic {
            let expectedStaging = try stagingDirectory(for: currentBundleURL)
            guard bundleURL.deletingLastPathComponent().standardizedFileURL == expectedStaging.standardizedFileURL else {
                throw BundlePlatformError.invalidArchive
            }
        }
        try verify(bundleURL: bundleURL, expectedVersion: release.version)
    }

    func install(stagedBundleURL: URL, currentBundleURL: URL, installability: Installability) throws {
        switch installability {
        case .automatic:
            try atomicSwap(stagedBundleURL: stagedBundleURL, currentBundleURL: currentBundleURL)
        case .requiresAdmin:
            if let administratorInstaller {
                do {
                    try administratorInstaller(stagedBundleURL, currentBundleURL)
                } catch let error as BundlePlatformError {
                    throw error
                } catch {
                    if Self.isUserCanceledError(error) { throw BundlePlatformError.userCanceled }
                    throw BundlePlatformError.replacementFailed
                }
            } else {
                let oldURL = stagedBundleURL.deletingLastPathComponent().appendingPathComponent("old", isDirectory: true)
                let shell = "rm -rf \(Self.shellQuote(oldURL.path)); mv \(Self.shellQuote(currentBundleURL.path)) \(Self.shellQuote(oldURL.path)) && if ! mv \(Self.shellQuote(stagedBundleURL.path)) \(Self.shellQuote(currentBundleURL.path)); then mv \(Self.shellQuote(oldURL.path)) \(Self.shellQuote(currentBundleURL.path)); exit 1; fi"
                let appleScriptCommand = shell
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"")
                let script = "do shell script \"\(appleScriptCommand)\" with administrator privileges"
                do {
                    _ = try commandRunner("/usr/bin/osascript", ["-e", script])
                } catch {
                    if Self.isUserCanceledError(error) { throw BundlePlatformError.userCanceled }
                    throw BundlePlatformError.replacementFailed
                }
            }
        case .manualOnly:
            throw BundlePlatformError.replacementFailed
        }
    }

    func relaunch(updatedBundleURL: URL) throws {
        let logURL = fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/SkillFlow/relaunch.log")
        try fileManager.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        rotateLog(at: logURL)
        let staging = (try? stagingDirectory(for: updatedBundleURL)) ?? cacheDirectory
        let oldBackupURL = staging.appendingPathComponent("old", isDirectory: true)
        let startupMarkerURL = staging.appendingPathComponent("relaunch-pending")
        try? Data("pending\n".utf8).write(to: startupMarkerURL, options: .atomic)
        let script = Self.relaunchScript(
            pid: ProcessInfo.processInfo.processIdentifier,
            appURL: updatedBundleURL,
            executableURL: executableURL(for: updatedBundleURL),
            logURL: logURL,
            oldBackupURL: oldBackupURL,
            startupMarkerURL: startupMarkerURL
        )
        try spawnDetached(arguments: ["/bin/sh", "-c", script, "skillflow-relaunch"])
    }

    func installOnQuit(stagedBundleURL: URL, currentBundleURL: URL) throws -> Bool {
        try atomicSwap(stagedBundleURL: stagedBundleURL, currentBundleURL: currentBundleURL)
        return true
    }

    func cleanupStaleStaging() throws {
        let directories = [
            currentBundleURL.deletingLastPathComponent().appendingPathComponent(".skillflow-update", isDirectory: true),
            cacheDirectory
        ]
        for directory in directories where fileManager.fileExists(atPath: directory.path) {
            let contents = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            // Clear the startup handshake marker first so a running relaunch helper immediately sees healthy boot.
            for item in contents where item.lastPathComponent == "relaunch-pending" {
                try? fileManager.removeItem(at: item)
            }
            for item in contents where item.lastPathComponent == "extracted"
                || item.lastPathComponent == "old"
                || item.lastPathComponent == "downloads"
                || item.pathExtension.lowercased() == "zip" {
                try? fileManager.removeItem(at: item)
            }
        }
    }

    static func relaunchScript(
        pid: Int32,
        appURL: URL,
        executableURL: URL,
        logURL: URL,
        oldBackupURL: URL? = nil,
        startupMarkerURL: URL? = nil,
        openCommand: String = "/usr/bin/open",
        startupVerifyChecks: Int = 12,
        startupVerifyIntervalSeconds: String = "0.5"
    ) -> String {
        let quotedApp = shellQuote(appURL.path)
        let quotedExec = shellQuote(executableURL.path)
        let quotedOpen = shellQuote(openCommand)
        let openInvocation = openCommand == "/usr/bin/open" ? "/usr/bin/open" : quotedOpen

        guard let oldBackupURL, let startupMarkerURL else {
            return """
            # This helper is spawned with POSIX_SPAWN_SETSID so it survives app exit.
            log=\(shellQuote(logURL.path))
            mkdir -p "$(dirname "$log")"
            if [ -f "$log" ] && [ "$(wc -c < "$log")" -gt 65536 ]; then mv "$log" "$log.1"; fi
            printf 'relaunch pid=%s app=%s\\n' \(pid) \(quotedApp) >> "$log"
            while kill -0 "\(pid)" 2>/dev/null; do sleep 0.1; done
            for delay in 0.5 1 1 2 2 3 4; do
              if \(openInvocation) -n \(quotedApp) >> "$log" 2>&1; then exit 0; fi
              sleep "$delay"
            done
            echo "open failed, falling back to executable" >> "$log"
            exec \(quotedExec)
            """
        }

        let quotedOldBackup = shellQuote(oldBackupURL.path)
        let quotedMarker = shellQuote(startupMarkerURL.path)
        return """
        # This helper is spawned with POSIX_SPAWN_SETSID so it survives app exit.
        log=\(shellQuote(logURL.path))
        app=\(quotedApp)
        exec_path=\(quotedExec)
        old_backup=\(quotedOldBackup)
        marker=\(quotedMarker)
        mkdir -p "$(dirname "$log")"
        if [ -f "$log" ] && [ "$(wc -c < "$log")" -gt 65536 ]; then mv "$log" "$log.1"; fi
        printf 'relaunch pid=%s app=%s\\n' \(pid) \(quotedApp) >> "$log"
        while kill -0 "\(pid)" 2>/dev/null; do sleep 0.1; done
        launched=0
        for delay in 0.5 1 1 2 2 3 4; do
          if \(openInvocation) -n "$app" >> "$log" 2>&1; then
            launched=1
            break
          fi
          sleep "$delay"
        done
        if [ "$launched" -eq 0 ]; then
          echo "open failed, falling back to executable" >> "$log"
          "$exec_path" >> "$log" 2>&1 &
          fallback_pid=$!
          sleep \(startupVerifyIntervalSeconds)
          if kill -0 "$fallback_pid" 2>/dev/null; then
            launched=1
          fi
        fi
        if [ "$launched" -eq 1 ]; then
          i=0
          while [ "$i" -lt \(startupVerifyChecks) ]; do
            if [ ! -f "$marker" ]; then
              exit 0
            fi
            sleep \(startupVerifyIntervalSeconds)
            i=$((i + 1))
          done
        fi
        is_new_app_running() {
          TARGET_EXEC="$exec_path" /bin/ps -axo pid=,command= 2>/dev/null | /usr/bin/awk -v self="$$" '
            BEGIN { target = ENVIRON["TARGET_EXEC"]; tlen = length(target) }
            {
              p = $1
              sub(/^[[:space:]]*[0-9]+[[:space:]]+/, "")
              if (p != self && tlen > 0 && ($0 == target || substr($0, 1, tlen + 1) == (target " "))) { found = 1; exit 0 }
            }
            END { exit(found ? 0 : 1) }
          '
        }
        if [ -f "$marker" ] && [ -d "$old_backup" ] && ! is_new_app_running; then
          echo "new app failed to start, rolling back to previous version" >> "$log"
          rm -rf "$app"
          if mv "$old_backup" "$app" >> "$log" 2>&1; then
            rm -f "$marker"
            \(openInvocation) -n "$app" >> "$log" 2>&1 || true
          fi
          exit 1
        fi
        """
    }

    private func atomicSwap(stagedBundleURL: URL, currentBundleURL: URL) throws {
        let staging = stagedBundleURL.deletingLastPathComponent()
        let oldURL = staging.appendingPathComponent("old", isDirectory: true)
        do {
            try? fileManager.removeItem(at: oldURL)
            try fileManager.moveItem(at: currentBundleURL, to: oldURL)
            do {
                try fileManager.moveItem(at: stagedBundleURL, to: currentBundleURL)
            } catch {
                try? fileManager.removeItem(at: currentBundleURL)
                try? fileManager.moveItem(at: oldURL, to: currentBundleURL)
                throw BundlePlatformError.replacementFailed
            }
        } catch let error as BundlePlatformError {
            throw error
        } catch {
            throw BundlePlatformError.replacementFailed
        }
    }

    private func verify(bundleURL: URL, expectedVersion: String) throws {
        guard let info = NSDictionary(contentsOf: bundleURL.appendingPathComponent("Contents/Info.plist")) as? [String: Any] else {
            throw BundlePlatformError.invalidArchive
        }
        guard info["CFBundleShortVersionString"] as? String == expectedVersion else {
            throw BundlePlatformError.invalidVersion
        }
        let identifier = info["CFBundleIdentifier"] as? String
        let expectedIdentifier = expectedBundleIdentifier ?? (Bundle(url: currentBundleURL)?.bundleIdentifier)
        if let expectedIdentifier, identifier != expectedIdentifier {
            throw BundlePlatformError.invalidBundleIdentifier
        }
        let executableName = (info["CFBundleExecutable"] as? String) ?? "SkillFlowDesktop"
        let executable = bundleURL.appendingPathComponent("Contents/MacOS").appendingPathComponent(executableName)
        do {
            let architectures = try commandRunner("/usr/bin/lipo", ["-archs", executable.path])
            guard DesktopUpdateInstaller.supportsArchitecture(architectures, expected: targetArchitecture) else {
                throw BundlePlatformError.invalidArchitecture
            }
            _ = try commandRunner("/usr/bin/codesign", ["--verify", "--deep", "--strict", bundleURL.path])
            let requirement = try commandRunner("/usr/bin/codesign", ["-dr", "-", bundleURL.path])
            if let identifier, !requirement.contains("identifier \"\(identifier)\"") {
                throw BundlePlatformError.invalidCodeSignature
            }
            if let currentTeam = currentTeamIdentifier(),
               !currentTeam.isEmpty {
                let details = try commandRunner("/usr/bin/codesign", ["-dv", "--verbose=4", bundleURL.path])
                guard details.contains("TeamIdentifier=\(currentTeam)") else {
                    throw BundlePlatformError.teamIdentifierMismatch
                }
            }
        } catch let error as BundlePlatformError {
            throw error
        } catch {
            throw BundlePlatformError.invalidCodeSignature
        }
    }

    private func executableURL(for bundleURL: URL) -> URL {
        let name = (Bundle(url: bundleURL)?.object(forInfoDictionaryKey: "CFBundleExecutable") as? String) ?? "SkillFlowDesktop"
        return bundleURL.appendingPathComponent("Contents/MacOS").appendingPathComponent(name)
    }

    private func currentTeamIdentifier() -> String? {
        if let expectedTeamIdentifier, !expectedTeamIdentifier.isEmpty {
            return expectedTeamIdentifier.caseInsensitiveCompare("not set") == .orderedSame ? nil : expectedTeamIdentifier
        }
        guard let details = try? commandRunner("/usr/bin/codesign", ["-dv", "--verbose=4", currentBundleURL.path]) else { return nil }
        guard let team = details.split(whereSeparator: \.isNewline)
            .first(where: { $0.hasPrefix("TeamIdentifier=") })
            .map({ String($0.dropFirst("TeamIdentifier=".count)).trimmingCharacters(in: .whitespacesAndNewlines) }),
              !team.isEmpty,
              team.caseInsensitiveCompare("not set") != .orderedSame else {
            return nil
        }
        return team
    }

    private static func statfsIsReadOnlyVolume(at url: URL) -> Bool {
        #if canImport(Darwin)
        var stats = statfs()
        guard statfs(url.path, &stats) == 0 else { return false }
        return (stats.f_flags & UInt32(MNT_RDONLY)) != 0
        #else
        return false
        #endif
    }

    static func isUserCanceledError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.code == -128 { return true }
        let message = nsError.localizedDescription.lowercased()
        return message.contains("-128") || message.contains("user canceled")
    }

    private func rotateLog(at url: URL) {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber,
              size.int64Value > 64 * 1024 else { return }
        try? fileManager.removeItem(at: url.appendingPathExtension("1"))
        try? fileManager.moveItem(at: url, to: url.appendingPathExtension("1"))
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func currentArchitecture() -> String {
        #if arch(x86_64)
        var translated: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0) == 0, translated == 1 { return "arm64" }
        return "x86_64"
        #elseif arch(arm64)
        return "arm64"
        #else
        return "universal"
        #endif
    }

    private static func runCommand(_ executable: String, _ arguments: [String]) throws -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let userInfo: [String: Any]? = message.isEmpty ? nil : [NSLocalizedDescriptionKey: message]
            throw NSError(domain: "MacOSBundlePlatformAdapter", code: Int(process.terminationStatus), userInfo: userInfo)
        }
        return String(decoding: output, as: UTF8.self)
    }

    private func spawnDetached(arguments: [String]) throws {
        #if canImport(Darwin)
        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else { throw BundlePlatformError.relaunchFailed }
        defer { posix_spawnattr_destroy(&attributes) }
        _ = posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID))

        var processID: pid_t = 0
        let executable = arguments[0]
        let result = executable.withCString { executable in
            var pointers: [UnsafeMutablePointer<CChar>?] = arguments.map { argument in
                argument.withCString { strdup($0) }
            }
            pointers.append(nil)
            defer { pointers.dropLast().forEach { free($0) } }
            return pointers.withUnsafeMutableBufferPointer { pointers in
                posix_spawn(&processID, executable, nil, &attributes, pointers.baseAddress, environ)
            }
        }
        guard result == 0 else { throw BundlePlatformError.relaunchFailed }
        #else
        let process = Process()
        process.executableURL = URL(fileURLWithPath: arguments[0])
        process.arguments = Array(arguments.dropFirst())
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        #endif
    }
}
