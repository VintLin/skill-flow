import Foundation

struct ResumableURLSessionDownloadAdapter: ArchiveDownloadAdapter {
    let sessionConfiguration: URLSessionConfiguration
    let stallTimeout: TimeInterval
    let backoff: [TimeInterval]
    let maxRetries: Int

    init(
        sessionConfiguration: URLSessionConfiguration = .default,
        stallTimeout: TimeInterval = 30,
        backoff: [TimeInterval] = [2, 4, 8, 16, 30],
        maxRetries: Int = 5
    ) {
        self.sessionConfiguration = sessionConfiguration
        self.stallTimeout = stallTimeout
        self.backoff = backoff
        self.maxRetries = maxRetries
    }

    func download(
        from sourceURL: URL,
        to destinationURL: URL,
        expectedSize: Int64?,
        progress: @Sendable @escaping (ArchiveDownloadProgress) -> Void
    ) async throws {
        try FileManager.default.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var attempt = 0
        while true {
            let existingBytes = fileSize(at: destinationURL)
            do {
                let result = try await DownloadAttempt(
                    sourceURL: sourceURL,
                    destinationURL: destinationURL,
                    existingBytes: existingBytes,
                    expectedSize: expectedSize,
                    configuration: configuration(forRetry: attempt),
                    stallTimeout: stallTimeout,
                    progress: progress
                ).run()
                if let expectedSize, result.receivedBytes != expectedSize {
                    throw ResumableDownloadError.incomplete(expected: expectedSize, actual: result.receivedBytes)
                }
                return
            } catch {
                guard attempt < maxRetries else { throw error }
                attempt += 1
                progress(ArchiveDownloadProgress(
                    receivedBytes: fileSize(at: destinationURL),
                    totalBytes: expectedSize,
                    speedBytesPerSecond: 0,
                    retryAttempt: attempt
                ))
                let delay = backoff[min(attempt - 1, max(0, backoff.count - 1))]
                if delay > 0 {
                    try await Task.sleep(for: .seconds(delay))
                }
            }
        }
    }

    private func configuration(forRetry attempt: Int) -> URLSessionConfiguration {
        let configuration = sessionConfiguration.copy() as! URLSessionConfiguration
        if attempt > 0 {
            configuration.httpShouldUsePipelining = false
            var headers = configuration.httpAdditionalHeaders ?? [:]
            headers["Connection"] = "close"
            configuration.httpAdditionalHeaders = headers
        }
        return configuration
    }

    private func fileSize(at url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
    }
}

enum ResumableDownloadError: LocalizedError, Equatable {
    case invalidResponse
    case invalidContentRange
    case stalled
    case incomplete(expected: Int64, actual: Int64)

    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "The update server returned an invalid response."
        case .invalidContentRange: return "The update server returned an invalid resume range."
        case .stalled: return "The update download stalled."
        case let .incomplete(expected, actual): return "The update download is incomplete. Expected \(expected) bytes, received \(actual)."
        }
    }
}

private final class DownloadAttempt: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let sourceURL: URL
    private let destinationURL: URL
    private let existingBytes: Int64
    private let expectedSize: Int64?
    private let configuration: URLSessionConfiguration
    private let stallTimeout: TimeInterval
    private let progress: @Sendable (ArchiveDownloadProgress) -> Void
    private let lock = NSLock()

    private var continuation: CheckedContinuation<DownloadResult, Error>?
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var fileHandle: FileHandle?
    private var receivedBytes: Int64
    private var totalBytes: Int64?
    private var lastDataAt = Date()
    private var samples: [(date: Date, bytes: Int64)] = []
    private var finished = false

    init(
        sourceURL: URL,
        destinationURL: URL,
        existingBytes: Int64,
        expectedSize: Int64?,
        configuration: URLSessionConfiguration,
        stallTimeout: TimeInterval,
        progress: @escaping @Sendable (ArchiveDownloadProgress) -> Void
    ) {
        self.sourceURL = sourceURL
        self.destinationURL = destinationURL
        self.existingBytes = existingBytes
        self.expectedSize = expectedSize
        self.configuration = configuration
        self.stallTimeout = stallTimeout
        self.progress = progress
        self.receivedBytes = existingBytes
    }

    struct DownloadResult: Sendable {
        let receivedBytes: Int64
    }

    func run() async throws -> DownloadResult {
        try await withCheckedThrowingContinuation { continuation in
            var request = URLRequest(url: sourceURL)
            if existingBytes > 0 {
                request.setValue("bytes=\(existingBytes)-", forHTTPHeaderField: "Range")
            }
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
            let task = session.dataTask(with: request)
            lock.lock()
            self.continuation = continuation
            self.session = session
            self.task = task
            self.lastDataAt = Date()
            lock.unlock()

            task.resume()
            Task { [weak self] in
                await self?.watchForStall()
            }
        }
    }

    private func watchForStall() async {
        while !isFinished {
            try? await Task.sleep(for: .milliseconds(100))
            let stalled = lock.withLock {
                !finished && Date().timeIntervalSince(lastDataAt) >= stallTimeout
            }
            if stalled {
                finish(.failure(ResumableDownloadError.stalled), cancelTask: true)
                return
            }
        }
    }

    private var isFinished: Bool {
        lock.lock()
        defer { lock.unlock() }
        return finished
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let response = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            finish(.failure(ResumableDownloadError.invalidResponse), cancelTask: false)
            return
        }

        do {
            try prepareFile(for: response)
            completionHandler(.allow)
            if response.statusCode == 416 {
                let bytes = lock.withLock { receivedBytes }
                finish(.success(DownloadResult(receivedBytes: bytes)), cancelTask: false)
            }
        } catch {
            completionHandler(.cancel)
            finish(.failure(error), cancelTask: true)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let update: ArchiveDownloadProgress?
        do {
            update = try lock.withLock {
                guard !finished, let handle = fileHandle else { return nil }
                try handle.write(contentsOf: data)
                receivedBytes += Int64(data.count)
                let now = Date()
                lastDataAt = now
                samples.append((now, receivedBytes))
                samples.removeAll { now.timeIntervalSince($0.date) > 5 }
                let currentBytes = receivedBytes
                let total = totalBytes
                let speed: Double
                if let first = samples.first, now.timeIntervalSince(first.date) > 0 {
                    speed = Double(currentBytes - first.bytes) / now.timeIntervalSince(first.date)
                } else {
                    speed = 0
                }
                return ArchiveDownloadProgress(
                    receivedBytes: currentBytes,
                    totalBytes: total ?? expectedSize,
                    speedBytesPerSecond: speed
                )
            }
        } catch {
            finish(.failure(error), cancelTask: true)
            return
        }
        if let update {
            progress(update)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure(error), cancelTask: false)
        } else {
            let bytes = lock.withLock { receivedBytes }
            finish(.success(DownloadResult(receivedBytes: bytes)), cancelTask: false)
        }
    }

    private func prepareFile(for response: HTTPURLResponse) throws {
        try lock.withLock {
            guard !finished else { throw CancellationError() }
            switch response.statusCode {
            case 200:
                receivedBytes = 0
                try openFileLocked(reset: true)
                totalBytes = response.expectedContentLength > 0 ? response.expectedContentLength : expectedSize
            case 206:
                guard let value = response.value(forHTTPHeaderField: "Content-Range"),
                      let range = parseContentRange(value),
                      range.start == existingBytes else {
                    throw ResumableDownloadError.invalidContentRange
                }
                receivedBytes = existingBytes
                totalBytes = range.total ?? expectedSize
                try openFileLocked(reset: false)
            case 416:
                guard existingBytes > 0,
                      let value = response.value(forHTTPHeaderField: "Content-Range"),
                      let range = parseContentRange(value),
                      range.total == existingBytes else {
                    throw ResumableDownloadError.invalidContentRange
                }
                receivedBytes = existingBytes
                totalBytes = existingBytes
                try openFileLocked(reset: false)
            default:
                throw ResumableDownloadError.invalidResponse
            }
        }
    }

    private func parseContentRange(_ value: String) -> (start: Int64, end: Int64, total: Int64?)? {
        let parts = value.replacingOccurrences(of: "bytes ", with: "").split(separator: "/", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        let total = parts[1] == "*" ? nil : Int64(parts[1])
        if parts[0].hasPrefix("*") {
            guard let total else { return nil }
            return (total, total, total)
        }
        let range = parts[0].split(separator: "-", maxSplits: 1)
        guard range.count == 2, let start = Int64(range[0]), let end = Int64(range[1]) else { return nil }
        return (start, end, total)
    }

    private func openFileLocked(reset: Bool) throws {
        if !FileManager.default.fileExists(atPath: destinationURL.path) {
            FileManager.default.createFile(atPath: destinationURL.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: destinationURL)
        if reset {
            try handle.truncate(atOffset: 0)
        } else {
            try handle.seekToEnd()
        }
        fileHandle = handle
    }

    private func finish(_ result: Swift.Result<DownloadResult, Error>, cancelTask: Bool) {
        let stolen: (
            continuation: CheckedContinuation<DownloadResult, Error>?,
            handle: FileHandle?,
            task: URLSessionDataTask?,
            session: URLSession?
        )? = lock.withLock {
            guard !finished else { return nil }
            finished = true
            let continuation = self.continuation
            let handle = self.fileHandle
            let task = self.task
            let session = self.session
            self.continuation = nil
            self.fileHandle = nil
            self.task = nil
            self.session = nil
            return (continuation, handle, task, session)
        }
        guard let stolen else { return }
        try? stolen.handle?.close()
        if cancelTask { stolen.task?.cancel() }
        stolen.session?.invalidateAndCancel()
        guard let continuation = stolen.continuation else { return }
        switch result {
        case let .success(value): continuation.resume(returning: value)
        case let .failure(error): continuation.resume(throwing: error)
        }
    }
}
