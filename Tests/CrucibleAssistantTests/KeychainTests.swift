import Foundation
import Testing

@testable import CrucibleAssistant

@Suite struct KeychainTests {
    /// In a service of its own, so the app's key is never touched.
    @Test func savesReadsAndDeletes() throws {
        let service = "Crucible-test-\(UUID().uuidString)"
        defer { Keychain.delete("key", service: service) }
        #expect(Keychain.read("key", service: service) == nil)
        try Keychain.save("first", as: "key", service: service)
        try Keychain.save("second", as: "key", service: service)
        #expect(Keychain.read("key", service: service) == "second")
        Keychain.delete("key", service: service)
        #expect(Keychain.read("key", service: service) == nil)
    }
}
