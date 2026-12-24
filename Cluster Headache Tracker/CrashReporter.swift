import Foundation
import Sentry

/// Reports crashes, uncaught exceptions, watchdog terminations and app hangs to
/// our own Bugsink in Germany, which takes the Sentry SDK's events.
///
/// This is a health diary, so a report says what the app's code was doing,
/// never who was using it or what they logged. Whatever watches screens, taps
/// or requests is off, and only the context listed here leaves the phone.
///
/// The SDK calls `scrub` on any thread, so nothing here belongs to the main actor.
enum CrashReporter {
    /// Lets the app send reports, not read them, so it can ship in the app.
    private static let productionDSN = "https://57f7f956df304bdebbc6c99a5a217a10@errors.plenty.is/11"

    /// Debug builds and tests report nothing. To try reporting, set
    /// `CLUSTER_HEADACHE_TRACKER_SENTRY_DSN` in the scheme's environment.
    private static let dsnOverrideEnvironmentKey = "CLUSTER_HEADACHE_TRACKER_SENTRY_DSN"

    static func start() {
        guard let dsn = Self.dsn() else { return }
        SentrySDK.start(options: options(dsn: dsn))
    }

    static func dsn(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        isDebug: Bool = AppConfig.isDebug
    ) -> String? {
        if let override = environment[dsnOverrideEnvironmentKey], !override.isEmpty {
            return override
        }

        return isDebug ? nil : productionDSN
    }

    static func options(dsn: String, isDebug: Bool = AppConfig.isDebug) -> Options {
        let options = Options()
        options.dsn = dsn
        options.releaseName = "cluster-headache-tracker-ios@\(AppConfig.appVersion)+\(AppConfig.buildNumber)"
        options.environment = isDebug ? "development" : "production"

        options.enableCrashHandler = true
        options.enableWatchdogTerminationTracking = true
        options.enableAppHangTracking = true

        // Without swizzling the SDK can't see taps, screens, requests or files.
        // The rest is off by name too, so it stays off if swizzling comes back.
        options.enableSwizzling = false
        options.enableNetworkBreadcrumbs = false
        options.enableCaptureFailedRequests = false
        options.enableNetworkTracking = false
        options.enableAutoPerformanceTracing = false
        options.enableUserInteractionTracing = false
        options.enableAutoSessionTracking = false
        options.sendClientReports = false
        options.sendDefaultPii = false
        options.attachScreenshot = false
        options.attachViewHierarchy = false
        // Strings found in memory near a crash can be anything on the page.
        options.enableMemoryIntrospection = false

        options.beforeBreadcrumb = { scrub($0) }
        options.beforeSend = { scrub($0) }
        return options
    }
}

extension CrashReporter {
    /// The only context a report keeps. Left out on purpose: the hash of the
    /// device's vendor identifier, the locale and time zone, and `user info`,
    /// which holds whatever an exception carried.
    private static let reportedContext: [String: Set<String>] = [
        "app": [
            "app_build", "app_id", "app_identifier", "app_memory", "app_start_time", "app_version",
            "build_type", "in_foreground", "is_active",
        ],
        "device": [
            "arch", "family", "free_memory", "low_power_mode", "memory_size", "model", "model_id",
            "simulator", "thermal_state", "usable_memory",
        ],
        "os": ["build", "name", "version"],
    ]

    static func scrub(_ event: Event) -> Event {
        // The SDK fills in an installation ID when nothing else names the user.
        event.user = nil
        event.request = nil
        event.extra = nil
        event.tags = nil
        event.serverName = nil
        event.transaction = nil
        event.message = event.message.map { SentryMessage(formatted: scrub($0.formatted)) }
        event.breadcrumbs = event.breadcrumbs?.compactMap { scrub($0) }

        var context: [String: [String: Any]] = [:]
        for (name, keys) in reportedContext {
            context[name] = event.context?[name]?.filter { keys.contains($0.key) }
        }
        event.context = context

        for exception in event.exceptions ?? [] {
            // The SDK writes the text of a hang itself: how long it lasted.
            if exception.mechanism?.type != "AppHang" {
                exception.value = exception.value.map { scrub($0) }
            }
            exception.mechanism?.desc = nil
            exception.mechanism?.data = nil
        }

        removeInstallFolder(from: event)
        return event
    }

    /// Keeps only whether the app was in use, and low memory warnings. Reports
    /// of watchdog terminations read these back from disk without going through
    /// `beforeSend`, so a breadcrumb has to be clean before it's recorded.
    static func scrub(_ breadcrumb: Breadcrumb) -> Breadcrumb? {
        let isLifecycle = breadcrumb.category == "app.lifecycle"
        let isMemoryWarning = breadcrumb.data?["action"] as? String == "LOW_MEMORY"
        return isLifecycle || isMemoryWarning ? breadcrumb : nil
    }

    /// The path of the app's code includes a folder unique to this install.
    private static func removeInstallFolder(from event: Event) {
        for image in event.debugMeta ?? [] {
            image.codeFile = image.codeFile.map { fileName($0) }
        }

        var stacktraces = (event.threads ?? []).compactMap(\.stacktrace)
        stacktraces += (event.exceptions ?? []).compactMap(\.stacktrace)
        for frame in stacktraces.flatMap(\.frames) {
            frame.package = frame.package.map { fileName($0) }
        }
    }

    private static func fileName(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }
}

extension CrashReporter {
    /// What an exception's text can quote from a page, a bridge message or an
    /// address, replaced in this order. What remains is the code's own wording,
    /// with the `File.swift:12` Swift puts in front of a fatal error.
    private static let redactions: [(pattern: String, replacement: String)] = [
        // Quoted text, also when the end was cut off.
        (#"(?s)"(?:\\.?|[^"\\])*(?:"|$)"#, "\"…\""),
        (#"(?s)“.*?(?:”|$)"#, "“…”"),
        (#"(?s)(?<!\w)'.*?(?:'(?!\w)|$)"#, "'…'"),
        // JSON and dictionaries, then the values of a Swift type: `Status(ongoing: true)`.
        (#"(?s)\{(?:.*\}|.*)"#, "{…}"),
        (#"(?s)(?<=\w)\((?:.*\)|.*)"#, "(…)"),
        // Queries and fragments, then IDs and tokens in a path.
        (#"(/[^\s?#]*)[?#]\S*"#, "$1"),
        (#"(?<=[^/]/)(?!(?:[a-z][a-z_-]*|\w+\.swift)(?![\w%~+=@-]|\.\w))[\w.%~+=@-]+"#, ":id"),
        // Dates and every other number, except a Swift line number.
        (#"(?<!\w|\.swift:)\d(?:[\w.:,+-]*\w)?"#, "#"),
    ]

    static func scrub(_ text: String) -> String {
        redactions.reduce(text) { text, redaction in
            text.replacingOccurrences(of: redaction.pattern, with: redaction.replacement, options: .regularExpression)
        }
    }
}
