import Foundation
import Testing
@testable import HomerunCore

@Suite struct RunnerSourceTests {
    let url = URL(string: "https://homerun.example.com")!

    @Test func aSignedInServiceWins() throws {
        #expect(try RunnerSource.select(serviceURL: url, hasServiceSession: true, hasToken: true) == .service(url))
    }

    @Test func theTokenWorksAlone() throws {
        #expect(try RunnerSource.select(serviceURL: nil, hasServiceSession: false, hasToken: true) == .token)
        #expect(try RunnerSource.select(serviceURL: url, hasServiceSession: false, hasToken: true) == .token)
    }

    @Test func nothingSetUpSaysWhatToDo() {
        #expect(throws: HomerunError.noCredentials) { try RunnerSource.select(serviceURL: nil, hasServiceSession: false, hasToken: false) }
        #expect(throws: HomerunError.self) { try RunnerSource.select(serviceURL: url, hasServiceSession: false, hasToken: false) }
    }
}
