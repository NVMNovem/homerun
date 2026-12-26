import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// Reads and writes whole lines on a connected socket, for the guest protocol (``GuestMessage``).
/// Reading is blocking and belongs to one thread; writing may come from any.
final class LineChannel: @unchecked Sendable {
    /// Far above any frame: a runner's output comes in pieces of at most 64 KB.
    static let maximumLine = 4 << 20

    private let descriptor: Int32
    private let writing = NSLock()
    private var buffer = Data()

    init(descriptor: Int32) { self.descriptor = descriptor }

    /// The next line without its newline; nil when the other side closed.
    func readLine() -> Data? {
        while true {
            if let newline = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<newline])
                buffer = Data(buffer[buffer.index(after: newline)...])
                return line
            }
            guard buffer.count < Self.maximumLine else { return nil }
            var chunk = [UInt8](repeating: 0, count: 64 << 10)
            let count = read(descriptor, &chunk, chunk.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            buffer.append(contentsOf: chunk[0..<count])
        }
    }

    /// False when the other side is gone.
    @discardableResult func write(_ data: Data) -> Bool {
        writing.withLock {
            data.withUnsafeBytes { bytes in
                var offset = 0
                while offset < bytes.count {
                    #if canImport(Glibc)
                    let count = Glibc.write(descriptor, bytes.baseAddress! + offset, bytes.count - offset)
                    #else
                    let count = Darwin.write(descriptor, bytes.baseAddress! + offset, bytes.count - offset)
                    #endif
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { return false }
                    offset += count
                }
                return true
            }
        }
    }
}
