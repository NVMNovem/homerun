import CryptoKit
import Darwin
import Foundation
import HomerunCore

/// ``ImageBuildBackend`` on the Mac: downloads with URLSession (resumed after a dropped
/// connection), the kernel from Kata Containers' release (the one Containerization tests with,
/// checksummed), the init filesystem from Apple's vminit image, and build VMs in `homerun-vm
/// provision` helpers.
public struct MacImageBuildBackend: ImageBuildBackend {
    let paths: HomerunPaths
    let host: HelperProcessHost
    let log: @Sendable (String) -> Void

    public init(paths: HomerunPaths, host: HelperProcessHost, log: @escaping @Sendable (String) -> Void) {
        self.paths = paths
        self.host = host
        self.log = log
    }

    /// The kernel: Kata Containers 3.17.0's arm64 guest kernel, which Containerization 0.33.3's
    /// `make fetch-default-kernel` uses. Pinned by SHA-256 (archive and kernel).
    public enum Kernel {
        public static let archive = URL(string: "https://github.com/kata-containers/kata-containers/releases/download/3.17.0/kata-static-3.17.0-arm64.tar.xz")!
        public static let archiveSHA256 = "647c7612e6edf789d5e14698c48c99d8bac15ad139ffaa1c8bb7d229f748d181"
        public static let member = "./opt/kata/share/kata-containers/vmlinux-6.12.28-153"
        public static let kernelSHA256 = "67bac9f416af4cdc9b151e4ba4962d6515e0ad7acc53816761cf964aa6af6ea0"
    }

    public func latestRunnerVersion() async throws -> String {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/actions/runner/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("homerun", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw HomerunError.host("GitHub did not say which runner version is the newest (\((response as? HTTPURLResponse)?.statusCode ?? 0))")
        }
        struct Release: Decodable { var tag_name: String }
        let tag = try JSONDecoder().decode(Release.self, from: data).tag_name
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard SwiftVersion(string: version) != nil else { throw HomerunError.host("unexpected runner release \(tag)") }
        return version
    }

    public func download(_ item: ProvisionDownload, into directory: URL,
                         progress: @escaping @Sendable (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(item.fileName)
        if FileManager.default.fileExists(atPath: destination.path) { progress(1); return }
        if destination.pathExtension == "ipsw" {
            try await LargeDownload(item.url, to: destination, progress: progress, log: log).run()
        } else {
            try await Self.fetch(item.url, to: destination, progress: progress, log: log)
        }
    }

    public var macOSBuildProblem: String? {
        MacRecipe.hostProblem(macOSMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    }

    public func latestMacOS() async throws -> MacRestoreImage {
        let answer = OutputBox()
        let code = try await host.runHelper("macos-latest", request: [String](), output: answer.append)
        let line = answer.text.split(separator: "\n").last { $0.hasPrefix("{") }
        guard code == 0, let line, let image = try? JSONDecoder().decode(MacRestoreImage.self, from: Data(line.utf8)) else {
            throw HomerunError.host("Apple did not say which macOS is the newest: \(answer.text.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return image
    }

    public func installMacOS(_ request: MacInstallRequest, output: @escaping @Sendable (String) -> Void) async throws -> Int32 {
        try await host.runHelper("macos-install", request: request, output: output)
    }

    public func ensureKernel(progress: @escaping @Sendable (Double) -> Void) async throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: paths.kernel.path) { progress(1); return }
        try fm.createDirectory(at: paths.downloads, withIntermediateDirectories: true)
        let archive = paths.downloads.appendingPathComponent(Kernel.archive.lastPathComponent)
        if !fm.fileExists(atPath: archive.path) {
            log("downloading the Linux kernel")
            try await Self.fetch(Kernel.archive, to: archive, progress: progress, log: log)
        }
        guard try Self.sha256(of: archive) == Kernel.archiveSHA256 else {
            try? fm.removeItem(at: archive)
            throw HomerunError.host("the kernel archive's checksum is wrong; it was deleted, try again")
        }
        let unpack = paths.downloads.appendingPathComponent("kernel-unpack")
        try? fm.removeItem(at: unpack)
        try fm.createDirectory(at: unpack, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: unpack) }
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xJf", archive.path, "-C", unpack.path, Kernel.member]
        try tar.run()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0 else { throw HomerunError.host("could not unpack the kernel (tar \(tar.terminationStatus))") }
        let kernel = unpack.appendingPathComponent(Kernel.member)
        guard try Self.sha256(of: kernel) == Kernel.kernelSHA256 else { throw HomerunError.host("the kernel's checksum is wrong") }
        try fm.createDirectory(at: paths.kernel.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: kernel, to: paths.kernel)
        try? fm.removeItem(at: archive)   // 290 MB; only the 15 MB kernel is needed
        log("the Linux kernel is in place")
    }

    public func ensureInitFilesystem() async throws {
        try await InitFilesystem.ensure(paths: paths)
    }

    public func provision(_ request: ProvisionRequest, output: @escaping @Sendable (String) -> Void) async throws -> Int32 {
        try await host.provision(request, output: output)
    }

    public func allocatedBytes(of path: String) -> UInt64 {
        let url = URL(fileURLWithPath: path)
        let files = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [url]
        return files.reduce(0) { sum, file in
            sum + UInt64((try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
    }

    // MARK: Downloads

    /// Downloads with up to six attempts, resuming where the last one stopped (spike S1: big
    /// downloads drop now and then).
    static func fetch(_ url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void,
                      log: @Sendable (String) -> Void) async throws {
        var resumeData: Data?
        var lastError: (any Error)?
        for attempt in 1...6 {
            try Task.checkCancellation()
            let delegate = ProgressDelegate(progress)
            do {
                let (file, response): (URL, URLResponse)
                if let resumeData {
                    (file, response) = try await URLSession.shared.download(resumeFrom: resumeData, delegate: delegate)
                } else {
                    (file, response) = try await URLSession.shared.download(for: URLRequest(url: url), delegate: delegate)
                }
                delegate.finish()
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200...299).contains(status) else {
                    try? FileManager.default.removeItem(at: file)
                    throw HomerunError.host("\(url.host ?? "the server") answered \(status) for \(url.lastPathComponent)")
                }
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: file, to: destination)
                progress(1)
                return
            } catch let error as URLError {
                delegate.finish()
                if error.code == .cancelled { throw CancellationError() }
                resumeData = error.downloadTaskResumeData
                lastError = error
                log("download of \(url.lastPathComponent) dropped (attempt \(attempt)): \(error.localizedDescription)")
                try await Task.sleep(for: .seconds(min(30, 2 * attempt)))
            }
        }
        throw HomerunError.host("could not download \(url.lastPathComponent): \(lastError.map { "\($0.localizedDescription)" } ?? "unknown error")")
    }

    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Collects a helper's output.
private final class OutputBox: @unchecked Sendable {
    private let lock = NSLock()
    private var collected = ""
    var text: String { lock.withLock { collected } }
    @Sendable func append(_ text: String) { lock.withLock { collected += text } }
}

/// Reports a download task's progress every half second.
private final class ProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let progress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var timer: Task<Void, Never>?

    init(_ progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let progress = progress
        let poll = Task {
            while !Task.isCancelled {
                progress(task.progress.fractionCompleted)
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        lock.withLock { timer = poll }
    }

    func finish() { lock.withLock { timer?.cancel(); timer = nil } }
}
