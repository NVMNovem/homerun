import Foundation
import Testing
@testable import HomerunCore

@Suite struct TokenExpiryTests {
    @Test func parsesGitHubsHeader() throws {
        let date = try #require(TokenExpiry.parse("2027-01-02 20:06:15 UTC"))
        #expect(date.timeIntervalSince1970 == 1_798_920_375)
    }

    @Test func warnsFourteenDaysAheadAndAfterExpiry() throws {
        let expiry = try #require(TokenExpiry.parse("2027-01-02 20:06:15 UTC"))
        #expect(TokenExpiry.warning(expiresAt: expiry, now: expiry.addingTimeInterval(-15 * 86_400)) == nil)
        #expect(TokenExpiry.warning(expiresAt: expiry, now: expiry.addingTimeInterval(-10 * 86_400 - 60))?.contains("in 10 days") == true)
        #expect(TokenExpiry.warning(expiresAt: expiry, now: expiry.addingTimeInterval(-3600))?.contains("today") == true)
        #expect(TokenExpiry.warning(expiresAt: expiry, now: expiry.addingTimeInterval(60))?.contains("has expired") == true)
    }
}
