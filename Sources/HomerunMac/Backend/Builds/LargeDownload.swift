import Foundation
import HomerunCore

/// Downloads a very large file (macOS, about 25 GB) into `<name>.partial` next to its destination
/// and continues there after a dropped connection, a cancelled build or a restarted agent.
final class LargeDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    /// Attempts in a row that bring nothing before it gives up.
    private static let fruitlessAttempts = 6

    private let url: URL
    private let destination: URL
    private let progress: @Sendable (Double) -> Void
    private let log: @Sendable (String) -> Void
    private var partial: URL { destination.appendingPathExtension("partial") }

    // Touched on the session's serial delegate queue only, while an attempt runs.
    private var file: FileHandle?
    private var received: Int64 = 0
    private var total: Int64 = 0
    private var failure: (any Error)?
    private var continuation: CheckedContinuation<Void, any Error>?
    private var lastReport = Date.distantPast

    init(_ url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void, log: @escaping @Sendable (String) -> Void) {
        self.url = url
        self.destination = destination
        self.progress = progress
        self.log = log
    }

    func run() async throws {
        var fruitless = 0
        while true {
            try Task.checkCancellation()
            let before = size()
            do {
                try await attempt(from: before)
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: partial, to: destination)
                progress(1)
                return
            } catch {
                try Task.checkCancellation()
                if error is HomerunError { throw error }
                fruitless = size() > before ? 0 : fruitless + 1
                log("download of \(url.lastPathComponent) stopped at \(size() >> 20) MB: \(error.localizedDescription)")
                guard fruitless < Self.fruitlessAttempts else {
                    throw HomerunError.host("could not download \(url.lastPathComponent): \(error.localizedDescription). The next build continues where it stopped")
                }
                try await Task.sleep(for: .seconds(5 * (fruitless + 1)))
            }
        }
    }

    private func size() -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: partial.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    private func attempt(from offset: Int64) async throws {
        if offset == 0 { _ = FileManager.default.createFile(atPath: partial.path, contents: nil) }
        file = try FileHandle(forWritingTo: partial)
        defer { try? file?.close(); file = nil }
        try file?.seekToEnd()
        (received, total, failure) = (offset, 0, nil)
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                task.resume()
            }
        } onCancel: { task.cancel() }
        guard total == 0 || received == total else { throw URLError(.networkConnectionLost) }
    }

    // MARK: URLSessionDataDelegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 206: break
        case 200:   // from the start, whatever we asked
            received = 0
            do { try file?.truncate(atOffset: 0) } catch { failure = error }
        case 416:   // nothing after what we have: start over with the next attempt
            try? file?.truncate(atOffset: 0)
            failure = URLError(.cannotDecodeRawData)
        case 500...599: failure = URLError(.badServerResponse)
        default: failure = HomerunError.host("\(url.host ?? "the server") answered \(status) for \(url.lastPathComponent)")
        }
        total = response.expectedContentLength > 0 ? received + response.expectedContentLength : 0
        completionHandler(failure == nil ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        do { try file?.write(contentsOf: data) } catch {
            failure = HomerunError.host("cannot write \(partial.path): \(error.localizedDescription)")
            dataTask.cancel()
            return
        }
        received += Int64(data.count)
        if total > 0, Date().timeIntervalSince(lastReport) > 0.5 {
            lastReport = Date()
            progress(Double(received) / Double(total))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let waiting = continuation
        continuation = nil
        if let error = failure ?? error { waiting?.resume(throwing: error) } else { waiting?.resume() }
    }
}
