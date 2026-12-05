import CryptoKit
import Darwin
import Foundation

/// A short id for this Mac and macOS user, part of every runner name (`homerun-<id>-<random>`),
/// so the reconciler tells this agent's orphans from another Mac's or user's live runners.
/// Derived, not random, so it survives reinstalling.
public enum MachineIdentity {
    public static var current: String {
        var uuid = [UInt8](repeating: 0, count: 16)
        var wait = timespec(tv_sec: 1, tv_nsec: 0)
        _ = gethostuuid(&uuid, &wait)
        let digest = SHA256.hash(data: Data(uuid) + Data("\(getuid())".utf8))
        return digest.prefix(3).map { String(format: "%02x", $0) }.joined()
    }
}
