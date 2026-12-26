import Testing
@testable import HomerunCore

@Suite struct DHCPLeasesTests {
    let leases = """
        {
        	name=runners-Virtual-Machine
        	ip_address=192.168.64.7
        	hw_address=1,5e:a:1:c:0:ff
        	identifier=1,5e:a:1:c:0:ff
        	lease=0x68f00000
        }
        {
        	ip_address=192.168.64.9
        	hw_address=1,5e:a:1:c:0:ff
        	lease=0x68f00010
        }
        {
        	ip_address=192.168.64.10
        	hw_address=1,5e:a:1:c:0:fe
        	lease=0x68f00020
        }
        """

    @Test func findsTheNewestLeaseWithoutLeadingZeros() {
        #expect(DHCPLeases.address(for: "5e:0a:01:0c:00:ff", in: leases) == "192.168.64.9")
        #expect(DHCPLeases.address(for: "5E:0A:01:0C:00:FE", in: leases) == "192.168.64.10")
        #expect(DHCPLeases.address(for: "5e:0a:01:0c:00:fd", in: leases) == nil)
        #expect(DHCPLeases.address(for: "5e:0a:01:0c:00:ff", in: "") == nil)
    }
}
