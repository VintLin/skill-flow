import Foundation

/// Watches SkillFlow's shared authority directory (`~/.skillflow` or `SKILL_FLOW_STATE_ROOT`)
/// for external mutations (e.g. CLI `add`, `import`, `apply`, `uninstall`) and notifies the
/// desktop runtime with debounced, fingerprint-verified change signals.
@MainActor
final class AuthorityStateWatcher {
    struct Fingerprint: Equatable {
        struct Entry: Equatable {
            let exists: Bool
            let size: UInt64
            let modifiedAt: TimeInterval
        }

        let manifest: Entry
        let lock: Entry
        let preferences: Entry
    }

    private static let watchedFiles = ("manifest.json", "lock.json", "preferences.json")

    private let stateRootURL: URL
    private let debounceInterval: Duration
    private let pollInterval: Duration
    private var directoryDescriptor: CInt = -1
    private nonisolated(unsafe) var directorySource: DispatchSourceFileSystemObject?
    private nonisolated(unsafe) var debounceTask: Task<Void, Never>?
    private nonisolated(unsafe) var pollTask: Task<Void, Never>?
    private var lastObservedFingerprint: Fingerprint?
    private var onChange: (() async -> Void)?

    init(
        stateRootURL: URL? = nil,
        debounceInterval: Duration = .milliseconds(350),
        pollInterval: Duration = .seconds(2)
    ) {
        self.stateRootURL = stateRootURL ?? Self.defaultStateRootURL()
        self.debounceInterval = debounceInterval
        self.pollInterval = pollInterval
    }

    deinit {
        debounceTask?.cancel()
        pollTask?.cancel()
        directorySource?.cancel()
    }

    static func defaultStateRootURL() -> URL {
        if let override = ProcessInfo.processInfo.environment["SKILL_FLOW_STATE_ROOT"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true).standardizedFileURL
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".skillflow", isDirectory: true)
            .standardizedFileURL
    }

    func start(onChange: @escaping () async -> Void) {
        self.onChange = onChange
        recordCurrentFingerprint()
        installDirectoryWatcherIfPossible()
        startPollingFallback()
    }

    func stop() {
        debounceTask?.cancel()
        debounceTask = nil
        pollTask?.cancel()
        pollTask = nil
        directorySource?.cancel()
        directorySource = nil
        onChange = nil
    }

    func recordCurrentFingerprint() {
        lastObservedFingerprint = currentFingerprint()
    }

    /// Returns `true` when on-disk authority files differ from the last recorded fingerprint.
    func hasExternalChange() -> Bool {
        let current = currentFingerprint()
        guard let previous = lastObservedFingerprint else {
            return false
        }
        return current != previous
    }

    /// Re-installs the directory watcher if the state root was created after launch,
    /// and returns `true` when authority files changed since the last recorded fingerprint.
    func pollAndReattachIfNeeded() -> Bool {
        if directorySource == nil {
            installDirectoryWatcherIfPossible()
        }
        return hasExternalChange()
    }

    func currentFingerprint() -> Fingerprint {
        Fingerprint(
            manifest: Self.fileEntry(at: stateRootURL.appendingPathComponent(Self.watchedFiles.0)),
            lock: Self.fileEntry(at: stateRootURL.appendingPathComponent(Self.watchedFiles.1)),
            preferences: Self.fileEntry(at: stateRootURL.appendingPathComponent(Self.watchedFiles.2))
        )
    }

    private func installDirectoryWatcherIfPossible() {
        guard directorySource == nil else { return }
        let path = stateRootURL.path
        guard FileManager.default.fileExists(atPath: path) else { return }

        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }
        directoryDescriptor = fd

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend, .attrib],
            queue: DispatchQueue.main
        )
        source.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleDebouncedCheck()
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        directorySource = source
        source.resume()
    }

    private func startPollingFallback() {
        pollTask?.cancel()
        let interval = pollInterval
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { return }
                if self.pollAndReattachIfNeeded() {
                    await self.onChange?()
                }
            }
        }
    }

    private func scheduleDebouncedCheck() {
        debounceTask?.cancel()
        let interval = debounceInterval
        debounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: interval)
            guard !Task.isCancelled, let self else { return }
            guard self.hasExternalChange() else { return }
            await self.onChange?()
        }
    }

    private static func fileEntry(at url: URL) -> Fingerprint.Entry {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return Fingerprint.Entry(exists: false, size: 0, modifiedAt: 0)
        }
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return Fingerprint.Entry(exists: true, size: size, modifiedAt: mtime)
    }
}
