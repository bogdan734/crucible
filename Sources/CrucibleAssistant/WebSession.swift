import Foundation

/// The URL session every provider talks through. It keeps nothing on disk: the shared session stores each request it
/// sent in `~/Library/Caches/<app>/Cache.db`, headers included, and the Claude API key is one of the headers.
public enum WebSession {
    public static let shared: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()
}
