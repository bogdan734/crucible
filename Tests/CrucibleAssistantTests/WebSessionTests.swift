import Foundation
import Testing

@testable import CrucibleAssistant

@Suite struct WebSessionTests {
    /// A cached request keeps its headers, and the Claude API key is one of them.
    @Test func theSessionKeepsNoCacheOnDisk() {
        let configuration = WebSession.shared.configuration
        #expect(configuration.urlCache == nil)
        #expect(configuration.requestCachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
        #expect(configuration.httpCookieStorage == nil)
    }
}
