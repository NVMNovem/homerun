import Foundation

/// Finds a VM's address in macOS's `/var/db/dhcpd_leases`, where the NAT network's DHCP server
/// keeps what it handed out.
public enum DHCPLeases {
    /// The address leased last to `mac`. The file drops leading zeros (`5e:a:1` for `5e:0a:01`).
    public static func address(for mac: String, in leases: String) -> String? {
        let wanted = octets(mac)
        var best: (address: String, lease: UInt64)?
        for block in leases.components(separatedBy: "{").dropFirst() {
            var fields: [String: String] = [:]
            for line in block.split(whereSeparator: \.isNewline) {
                let pair = line.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1).map(String.init)
                if pair.count == 2 { fields[pair[0]] = pair[1] }
            }
            guard let address = fields["ip_address"],
                  let hardware = fields["hw_address"]?.split(separator: ",").last, octets(String(hardware)) == wanted else { continue }
            let lease = fields["lease"].flatMap { UInt64($0.dropFirst(2), radix: 16) } ?? 0
            if best == nil || lease >= best!.lease { best = (address, lease) }
        }
        return best?.address
    }

    private static func octets(_ mac: String) -> [Int?] { mac.split(separator: ":").map { Int($0, radix: 16) } }
}
