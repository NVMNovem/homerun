import Foundation
import Testing
@testable import HomerunCore

@Suite struct RedactedTests {
    @Test func noTextualFormShowsTheSecret() {
        let secret = Redacted("ghp_SECRET")
        var dumped = ""
        dump(secret, to: &dumped)
        for text in ["\(secret)", String(describing: secret), String(reflecting: secret), dumped,
                     "\(JITRunner(id: 1, name: "n", target: .organization("o"), encodedConfiguration: secret))"] {
            #expect(!text.contains("ghp_SECRET"), "\(text)")
        }
        #expect(secret.value == "ghp_SECRET")
    }
}
