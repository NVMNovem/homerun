import Foundation
import Testing
@testable import HomerunCore

@Suite struct GuestMessageTests {
    @Test func messagesSurviveTheWireAsOneLineEach() {
        let start = GuestMessage.ToGuest.start(jitConfig: Redacted("abc=="), entrypoint: "#!/bin/bash\necho \"hi\"\n")
        for message in [start, .stop] {
            let data = GuestMessage.encode(message)
            #expect(data.filter { $0 == 0x0A }.count == 1 && data.last == 0x0A)
            #expect(GuestMessage.decodeToGuest(data.dropLast()) == message)
        }
        for message in [GuestMessage.FromGuest.hello(version: 1), .output(Data([0xFF, 0x0A, 0x00])), .exited(3), .failed("no\nway")] {
            let data = GuestMessage.encode(message)
            #expect(data.filter { $0 == 0x0A }.count == 1)
            #expect(GuestMessage.decodeFromGuest(data.dropLast()) == message)
        }
    }

    /// The agent in an image may be older or newer than Homerun: this wire format may not change
    /// without a new version.
    @Test func theFormatIsStable() {
        #expect(GuestMessage.decodeFromGuest(Data(#"{"type":"hello","version":1}"#.utf8)) == .hello(version: 1))
        #expect(GuestMessage.decodeFromGuest(Data(#"{"type":"output","data":"aGkK"}"#.utf8)) == .output(Data("hi\n".utf8)))
        #expect(GuestMessage.decodeFromGuest(Data(#"{"type":"exited","code":0}"#.utf8)) == .exited(0))
        #expect(GuestMessage.decodeToGuest(Data(#"{"type":"start","version":1,"jit":"j","entrypoint":"e"}"#.utf8))
                == .start(jitConfig: Redacted("j"), entrypoint: "e"))
    }

    @Test func anythingElseIsSkipped() {
        #expect(GuestMessage.decodeToGuest(Data("nonsense".utf8)) == nil)
        #expect(GuestMessage.decodeToGuest(Data(#"{"type":"start","jit":"","entrypoint":"x"}"#.utf8)) == nil)
        #expect(GuestMessage.decodeFromGuest(Data(#"{"type":"later"}"#.utf8)) == nil)
    }
}
