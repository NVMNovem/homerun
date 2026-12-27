import Foundation
import Testing
@testable import HomerunCore

@Suite struct SecretScrubberTests {
    /// Made-up values, put together here so that no scanner takes them for real ones.
    static let secrets = [
        "ghp_" + String(repeating: "a1B2", count: 9),
        "ghs_123456_eyJhbGciOi.eyJpc3MiOiIx.c2lnbmF0dXJl",
        "github_pat_" + String(repeating: "A1b2C3", count: 10),
        "eyJ" + String(repeating: "abcDEF123", count: 40) + "==",
        "eyJhbGciOiJSUzI1NiJ9.eyJzdWIiOiIxMjM0In0.c2lnbmF0dXJlLXBhcnQ",
        "AKIA" + "ABCDEFGHIJKLMNOP",
    ]

    @Test(arguments: secrets) func tokenShapedStringsGo(_ secret: String) {
        let out = SecretScrubber.scrub("before \(secret) after")
        #expect(out == "before <redacted> after")
    }

    @Test func secretsNamedByTheirContextGo() {
        for line in ["Authorization: Bearer abcdef123456", "MY_TOKEN=hunter2hunter2", "\"client_secret\": \"hunter2hunter2\"",
                     "password: hunter2hunter2", "https://me:hunter2hunter2@github.com/a/b"] {
            #expect(!SecretScrubber.scrub(line).contains("hunter2"), "\(line)")
            #expect(!SecretScrubber.scrub(line).contains("abcdef123456"), "\(line)")
        }
        #expect(SecretScrubber.scrub("https://me:hunter2hunter2@github.com/a/b") == "https://<redacted>@github.com/a/b")
    }

    @Test func aPrivateKeyGoesAlsoWhenTheLogCutsIt() {
        let line = String(repeating: "aB3/", count: 16)
        let begin = "-----BEGIN RSA PRIVATE" + " KEY-----", end = "-----END RSA PRIVATE" + " KEY-----"
        #expect(SecretScrubber.scrub("a\n\(begin)\n\(line)\n\(line)\n\(end)\nb") == "a\n<redacted>\nb")
        #expect(SecretScrubber.scrub("a\n\(begin)\n\(line)") == "a\n<redacted>")
        #expect(!SecretScrubber.scrub("\(line)\n\(line)\n\(end)\nb").contains(line))
    }

    @Test func ordinaryLogLinesStay() {
        for line in ["2026-12-27T10:00:00Z Running job: build", "commit 4ebe49e0c1f2a3b4c5d6e7f8091a2b3c4d5e6f70",
                     "sha256:0c3cb5ee1d26d362bed002529027e9eda5389bd67319a2bb0734ede78be6e122", "token replaced",
                     "signed in to homerun.novem.international as vdk", "https://github.com/NVMNovem/homerun/actions/runs/1"] {
            #expect(SecretScrubber.scrub(line) == line)
        }
    }
}
