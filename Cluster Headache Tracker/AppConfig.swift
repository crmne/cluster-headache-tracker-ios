import Foundation

enum AppConfig {
    static let productionBaseURL = URL(string: "https://clusterheadachetracker.com")!

    /// Set `CLUSTER_HEADACHE_TRACKER_BASE_URL` in the scheme's environment to
    /// point the app at a local Rails server (local network HTTP is allowed).
    private static let baseURLOverrideEnvironmentKey = "CLUSTER_HEADACHE_TRACKER_BASE_URL"

    static var baseURL: URL {
        if let override = ProcessInfo.processInfo.environment[baseURLOverrideEnvironmentKey],
           let url = URL(string: override)
        {
            return url
        }

        return productionBaseURL
    }

    static var bundledPathConfigurationURL: URL {
        Bundle.main.url(forResource: "path-configuration", withExtension: "json")!
    }

    static var remotePathConfigurationURL: URL {
        baseURL.appendingPathComponent("configurations/ios_v2.json")
    }

    static var logsURL: URL {
        baseURL.appendingPathComponent("headache_logs")
    }

    static var chartsURL: URL {
        baseURL.appendingPathComponent("charts")
    }

    static var newHeadacheLogURL: URL {
        baseURL.appendingPathComponent("headache_logs/new")
    }

    static var settingsURL: URL {
        baseURL.appendingPathComponent("settings")
    }

    static var medicationsURL: URL {
        baseURL.appendingPathComponent("medications")
    }

    static var signInURL: URL {
        baseURL.appendingPathComponent("users/sign_in")
    }

    static let compatibilityAuthenticationRefreshPath = "/recede_historical_location"

    static let authenticationPaths: Set<String> = [
        "/users/sign_in",
        "/users/sign_up",
        "/users/password/new",
        "/users/password/edit",
        "/users/password",
        "/login",
        "/signup",
        "/register",
    ]

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0"
    }

    static var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }

    static var applicationUserAgentPrefix: String {
        "ClusterHeadacheTracker; platform=ios; version=\(appVersion); build=\(buildNumber);"
    }

    static func isAuthenticationURL(_ url: URL) -> Bool {
        authenticationPaths.contains(url.path)
    }

    static let signOutPath = "/users/sign_out"

    static func isSignOutURL(_ url: URL) -> Bool {
        url.path == signOutPath
    }

    static func isCompatibilityAuthenticationRefreshURL(_ url: URL) -> Bool {
        url.path == compatibilityAuthenticationRefreshPath
    }

    static var isDebug: Bool {
        #if DEBUG
            return true
        #else
            return false
        #endif
    }
}
