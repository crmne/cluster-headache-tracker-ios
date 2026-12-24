@testable import Cluster_Headache_Tracker
import Foundation
import Sentry
import Testing

struct CrashReporterTests {
    static let testDSN = "https://key@errors.example.com/1"

    // MARK: - Setup

    @Test func onlyReleaseBuildsReport() {
        #expect(CrashReporter.dsn(environment: [:], isDebug: true) == nil)
        #expect(CrashReporter.dsn(environment: [:], isDebug: false)?.contains("@errors.plenty.is/") == true)
    }

    @Test func theEnvironmentOverridesTheDSN() {
        let key = "CLUSTER_HEADACHE_TRACKER_SENTRY_DSN"
        #expect(CrashReporter.dsn(environment: [key: Self.testDSN], isDebug: true) == Self.testDSN)
        #expect(CrashReporter.dsn(environment: [key: Self.testDSN], isDebug: false) == Self.testDSN)
        #expect(CrashReporter.dsn(environment: [key: ""], isDebug: true) == nil)
    }

    @Test func reportsNameTheReleaseAndEnvironment() {
        let options = CrashReporter.options(dsn: Self.testDSN, isDebug: false)
        #expect(options.releaseName == "cluster-headache-tracker-ios@\(AppConfig.appVersion)+\(AppConfig.buildNumber)")
        #expect(options.environment == "production")
        #expect(CrashReporter.options(dsn: Self.testDSN, isDebug: true).environment == "development")
    }

    @Test func capturesCrashesWatchdogTerminationsAndHangs() {
        let options = CrashReporter.options(dsn: Self.testDSN)
        #expect(options.enableCrashHandler)
        #expect(options.enableWatchdogTerminationTracking)
        #expect(options.enableAppHangTracking)
        #expect(options.beforeSend != nil)
        #expect(options.beforeBreadcrumb != nil)
    }

    /// Several of these are off by default. An SDK update that changes a
    /// default has to fail here.
    @Test func everythingThatSeesContentIsOff() {
        let options = CrashReporter.options(dsn: Self.testDSN)
        #expect(!options.sendDefaultPii)
        #expect(!options.enableSwizzling)
        #expect(!options.enableNetworkBreadcrumbs)
        #expect(!options.enableCaptureFailedRequests)
        #expect(!options.enableNetworkTracking)
        #expect(!options.enableAutoPerformanceTracing)
        #expect(!options.enableUserInteractionTracing)
        #expect(!options.enableAutoSessionTracking)
        #expect(!options.enableMemoryIntrospection)
        #expect(!options.enableScopePersistence)
        #expect(!options.enableLogs)
        #expect(!options.enableMetricKit)
        #expect(!options.enableSpotlight)
        #expect(!options.attachScreenshot)
        #expect(!options.attachViewHierarchy)
        #expect(!options.isTracingEnabled)
        #expect(options.configureProfiling == nil)
        #expect(options.sessionReplay.sessionSampleRate == 0)
        #expect(options.sessionReplay.onErrorSampleRate == 0)
    }

    // MARK: - Events

    @Test func eventsDropWhoAndWhat() {
        let event = Event(level: .fatal)
        event.user = User(userId: "installation-id")
        event.request = SentryRequest()
        event.extra = ["startedAt": "2026-10-02T12:30:00Z"]
        event.tags = ["username": "someone"]
        event.serverName = "Someone's iPhone"
        event.transaction = "/headache_logs/123"
        event.message = SentryMessage(formatted: "Visit to https://clusterheadachetracker.com/headache_logs/123?locale=de failed")

        let scrubbed = CrashReporter.scrub(event)

        #expect(scrubbed.user == nil)
        #expect(scrubbed.request == nil)
        #expect(scrubbed.extra == nil)
        #expect(scrubbed.tags == nil)
        #expect(scrubbed.serverName == nil)
        #expect(scrubbed.transaction == nil)
        #expect(scrubbed.message?.formatted == "Visit to https://clusterheadachetracker.com/headache_logs/:id failed")
    }

    @Test func eventsKeepOnlyTheListedContext() throws {
        let event = Event(level: .fatal)
        event.context = [
            "app": ["app_version": "2.2.0", "in_foreground": true, "device_app_hash": "abc", "view_names": ["WebViewController"]],
            "device": ["model": "iPhone18,1", "free_memory": 512, "locale": "de_DE"],
            "os": ["name": "iOS", "version": "27.0"],
            "culture": ["timezone": "Europe/Berlin"],
            "user info": ["startedAt": "2026-10-02T12:30:00Z"],
        ]

        let context = try #require(CrashReporter.scrub(event).context)

        #expect(context.keys.sorted() == ["app", "device", "os"])
        #expect(context["app"]?.keys.sorted() == ["app_version", "in_foreground"])
        #expect(context["device"]?.keys.sorted() == ["free_memory", "model"])
        #expect(context["os"]?.keys.sorted() == ["name", "version"])
    }

    @Test func exceptionsKeepTheirTypeAndLoseWhatTheyQuote() {
        let exception = Exception(value: "Can't show \"Ongoing since 14:30\"", type: "NSInvalidArgumentException")
        let mechanism = Mechanism(type: "nsexception")
        mechanism.desc = "Ongoing since 14:30"
        mechanism.data = ["crash_info_messages": ["Status(ongoing: true)"]]
        exception.mechanism = mechanism
        let event = Event(level: .fatal)
        event.exceptions = [exception]

        let scrubbed = CrashReporter.scrub(event).exceptions?.first

        #expect(scrubbed?.type == "NSInvalidArgumentException")
        #expect(scrubbed?.value == "Can't show \"…\"")
        #expect(scrubbed?.mechanism?.type == "nsexception")
        #expect(scrubbed?.mechanism?.desc == nil)
        #expect(scrubbed?.mechanism?.data == nil)
    }

    @Test func hangsKeepHowLongTheyLasted() {
        let exception = Exception(value: "App hanging between 2.0 and 3.1 seconds.", type: "App Hang Fully Blocked")
        exception.mechanism = Mechanism(type: "AppHang")
        let event = Event(level: .error)
        event.exceptions = [exception]

        #expect(CrashReporter.scrub(event).exceptions?.first?.value == "App hanging between 2.0 and 3.1 seconds.")
    }

    @Test func codePathsLoseTheInstallFolder() {
        let path = "/private/var/containers/Bundle/Application/6E1C2A04-5C0B-4E0B-9E43-0C7B6A3A1D11/Cluster Headache Tracker.app/Cluster Headache Tracker"
        let image = DebugMeta()
        image.codeFile = path
        let frames = [Frame(), Frame()]
        frames.forEach { $0.package = path }
        let thread = SentryThread(threadId: 0)
        thread.stacktrace = SentryStacktrace(frames: [frames[0]], registers: [:])
        let exception = Exception(value: nil, type: "SIGABRT")
        exception.stacktrace = SentryStacktrace(frames: [frames[1]], registers: [:])
        let event = Event(level: .fatal)
        event.debugMeta = [image]
        event.threads = [thread]
        event.exceptions = [exception]

        _ = CrashReporter.scrub(event)

        #expect(image.codeFile == "Cluster Headache Tracker")
        #expect(frames.map(\.package) == ["Cluster Headache Tracker", "Cluster Headache Tracker"])
    }

    // MARK: - Breadcrumbs

    func breadcrumb(_ category: String, _ data: [String: Any]) -> Breadcrumb {
        let breadcrumb = Breadcrumb(level: .info, category: category)
        data.forEach { breadcrumb.setData(value: $0.value, key: $0.key) }
        return breadcrumb
    }

    @Test func breadcrumbsKeepOnlyLifecycleAndLowMemory() {
        #expect(CrashReporter.scrub(breadcrumb("app.lifecycle", ["state": "background"])) != nil)
        #expect(CrashReporter.scrub(breadcrumb("device.event", ["action": "LOW_MEMORY"])) != nil)

        #expect(CrashReporter.scrub(breadcrumb("device.event", ["action": "TIMEZONE_CHANGE"])) == nil)
        #expect(CrashReporter.scrub(breadcrumb("http", ["url": "https://clusterheadachetracker.com/headache_logs"])) == nil)
        #expect(CrashReporter.scrub(breadcrumb("widget-status", ["startedAt": "2026-10-02T12:30:00Z"])) == nil)
    }

    @Test func eventsLoseBreadcrumbsThatBypassedTheCallback() {
        let event = Event(level: .error)
        event.breadcrumbs = [breadcrumb("app.lifecycle", ["state": "active"]), breadcrumb("widget-status", ["ongoing": true])]
        #expect(CrashReporter.scrub(event).breadcrumbs?.map(\.category) == ["app.lifecycle"])
    }

    // MARK: - Text

    @Test(arguments: [
        // Addresses lose the query, the fragment and any ID or token.
        ("https://clusterheadachetracker.com/headache_logs/new?start=2026-10-02#notes", "https://clusterheadachetracker.com/headache_logs/new"),
        ("Visiting https://clusterheadachetracker.com/headache_logs/123/edit.", "Visiting https://clusterheadachetracker.com/headache_logs/:id/edit."),
        ("https://clusterheadachetracker.com/shared_logs/tXb7Kq2LmN9pRs4VwYz8Ac3D", "https://clusterheadachetracker.com/shared_logs/:id"),
        ("Failed on /headache_logs/123?locale=de", "Failed on /headache_logs/:id"),
        // Bridge messages, whichever way they get printed.
        (#"Bad payload {"ongoing":true,"startedAt":"2026-10-02T12:30:00Z"}"#, "Bad payload {…}"),
        (#"Bad payload "{\"ongoing\":true,\"startedAt\":\"2026-10-02T12:30:00Z\"}" received"#, "Bad payload \"…\" received"),
        (#"Bad payload "{\"ongoing\":true,\"startedAt\":\"2026-10-02T12:3\"#, "Bad payload \"…\""),
        ("Bad status MessageData(ongoing: true, startedAt: Optional(2026-10-02 12:30:00 +0000), attacksToday: 3)", "Bad status MessageData(…)"),
        ("Bad date 2026-10-02 12:30:00 +0000", "Bad date # # +#"),
        ("Bad date 2026-10-02T12:30:00.000Z", "Bad date #"),
        // Titles and other quoted text.
        ("<UIBarButtonItem: 0x103e0a2b0; title='It's worse today'> is invalid", "<UIBarButtonItem: #; title='…'> is invalid"),
        ("Can't find “Oxygen” in the page's menu", "Can't find “…” in the page's menu"),
    ])
    func textLosesWhatThePageSaid(text: String, expected: String) {
        #expect(CrashReporter.scrub(text) == expected)
    }

    @Test(arguments: [
        "Cluster_Headache_Tracker/Tabs.swift:42: Fatal error: Unexpectedly found nil while unwrapping an Optional value",
        "-[Cluster_Headache_Tracker.WebViewController foo:]: unrecognized selector sent to instance #",
        "The OS watchdog terminated your app, possibly because it overused RAM.",
        "This application is modifying the autolayout engine from a background thread",
    ])
    func textKeepsWhatTheCodeSaid(text: String) {
        #expect(CrashReporter.scrub(text) == text)
    }
}
