import XCTest

/// Takes the App Store screenshots from a local server holding the synthetic
/// `screenshots` account (never real data), as attachments of the result
/// bundle. `Scripts/store-screenshots.sh` runs it on each required device and
/// copies the images into `fastlane/screenshots/en-US`. Skipped unless the
/// runner gets a server and the account:
///
///     TEST_RUNNER_CHT_PREVIEW_URL=http://localhost:3078 \
///     TEST_RUNNER_CHT_DEMO_USERNAME=screenshots TEST_RUNNER_CHT_DEMO_PASSWORD=... \
///       xcodebuild test -only-testing:"Cluster Headache TrackerUITests/StoreScreenshotsUITests" ...
final class StoreScreenshotsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Light mode: the attack screen, an attack in progress, the logs, charts,
    /// medications and everything logged. The account comes with an attack in
    /// progress; the attack screen only shows once that has ended, so it's last.
    @MainActor
    func testStoreScreenshots() throws {
        try launchSignedIn()

        app.open(URL(string: "clusterheadachetracker://current_attack")!)
        waitForPage(with: "Add notes or another medication")
        capture("2_current_attack")
        closeSheet()

        tab("Logs")
        waitForPage(with: "This week")
        capture("3_logs")

        tab("Charts")
        waitForPage(with: "Attacks per week")
        capture("4_charts")
        scroll(2)
        capture("5_more_charts")

        tab("Medications")
        waitForPage(with: "For attacks")
        capture("6_medications")

        tab("Logs")
        sleep(2)
        let everything = app.webViews.links.matching(NSPredicate(format: "label CONTAINS %@", "Everything")).firstMatch
        XCTAssertTrue(everything.waitForExistence(timeout: 10), "No Everything link")
        for _ in 0 ..< 6 where !everything.isHittable {
            app.webViews.firstMatch.swipeDown()
            sleep(1)
        }
        everything.tap()
        waitForPage(with: "Yesterday")
        capture("7_everything")

        app.open(URL(string: "clusterheadachetracker://current_attack")!)
        waitForPage(with: "Add notes or another medication")
        // The page behind the sheet has a button to end the attack too, a smaller one that
        // XCUITest also takes for hittable.
        let ends = app.webViews.buttons.matching(NSPredicate(format: "label == %@", "End attack"))
        let end = try XCTUnwrap(ends.allElementsBoundByIndex.max { $0.frame.height < $1.frame.height }, "No way to end the attack")
        end.tap()
        XCTAssertTrue(element("Add notes or another medication").waitForNonExistence(timeout: 60), "The attack didn't end")
        sleep(3)
        // Ending it opens the questions about how it went: a fresh start skips them.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.navigationBars["Headache Logs"].waitForExistence(timeout: 60), "No logs after starting again")
        sleep(3)
        tab("New")
        waitForPage(with: "Tap your pain level")
        capture("1_start_attack")
    }

    /// Run with the simulator in dark mode (`xcrun simctl ui <udid> appearance dark`),
    /// after the light run: the attack screen as it looks at night.
    @MainActor
    func testDarkModeScreenshot() throws {
        try launchSignedIn()

        tab("New")
        waitForPage(with: "Tap your pain level")
        capture("8_start_attack_dark")
    }

    @MainActor
    private func launchSignedIn() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let baseURL = environment["CHT_PREVIEW_URL"],
              let username = environment["CHT_DEMO_USERNAME"],
              let password = environment["CHT_DEMO_PASSWORD"]
        else {
            throw XCTSkip("Set CHT_PREVIEW_URL, CHT_DEMO_USERNAME and CHT_DEMO_PASSWORD to take store screenshots")
        }
        guard let host = URL(string: baseURL)?.host()?.lowercased(),
              host != "clusterheadachetracker.com", !host.hasSuffix(".clusterheadachetracker.com")
        else {
            throw XCTSkip("Store screenshots are taken from a local server with synthetic data, never production")
        }

        app = XCUIApplication()
        app.launchEnvironment["CLUSTER_HEADACHE_TRACKER_BASE_URL"] = baseURL
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        // A fresh install asks to sign in in a sheet once the first page
        // answers 401 (the logs' navigation bar is already there behind it);
        // a remembered session never shows the sheet.
        let signInSheet = app.navigationBars["Sign in to your account"]
        let signedIn = app.navigationBars["Headache Logs"]
        if signInSheet.waitForExistence(timeout: 45) {
            let usernameField = app.webViews.textFields.firstMatch
            XCTAssertTrue(usernameField.waitForExistence(timeout: 30))
            // Typing while the sign-in page still settles loses keystrokes.
            sleep(3)
            fill(usernameField, with: username)
            XCTAssertEqual(usernameField.value as? String, username, "The username didn't stick")
            let passwordField = app.webViews.secureTextFields.firstMatch
            focus(passwordField)
            passwordField.typeText(password)
            app.webViews.buttons["Sign in"].firstMatch.tap()
            XCTAssertTrue(signInSheet.waitForNonExistence(timeout: 60), "Didn't get past signing in")
        }

        XCTAssertTrue(signedIn.waitForExistence(timeout: 60), "No logs after signing in")
        sleep(5)
    }

    /// Types into a web field until it holds the text: a busy simulator drops keystrokes.
    @MainActor
    private func fill(_ field: XCUIElement, with text: String) {
        for _ in 0 ..< 3 {
            focus(field)
            let current = (field.value as? String) ?? ""
            if !current.isEmpty {
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
            }
            field.typeText(text)
            if field.value as? String == text { return }
            sleep(1)
        }
    }

    /// Taps a web field until it has the keyboard: typing before that fails the test.
    @MainActor
    private func focus(_ field: XCUIElement) {
        for _ in 0 ..< 5 {
            field.tap()
            for _ in 0 ..< 3 {
                if field.value(forKey: "hasKeyboardFocus") as? Bool == true { return }
                sleep(1)
            }
        }
    }

    /// The tab bar shrinks to a single button while a page scrolls down on iOS 26
    /// and later; scroll back up until the tab is there again.
    @MainActor
    private func tab(_ title: String) {
        if !app.tabButton(title).exists {
            // Tapping the status bar scrolls the page back to the top.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.01)).tap()
            sleep(2)
        }
        for _ in 0 ..< 8 where !app.tabButton(title).exists {
            let webView = app.webViews.firstMatch
            webView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
                .press(forDuration: 0.05, thenDragTo: webView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)))
            sleep(1)
        }
        app.tabButton(title).tap()
    }

    /// Pages take their time from a development server on a busy machine. Once the
    /// text is there, a moment for the fonts and the bars to settle.
    @MainActor
    private func waitForPage(with text: String) {
        XCTAssertTrue(element(text).waitForExistence(timeout: 120), "No page with \(text)")
        sleep(3)
    }

    @MainActor
    private func element(_ text: String) -> XCUIElement {
        app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label == %@", text)).firstMatch
    }

    /// Drags the page by whole steps from the same spot, so every run frames the same content.
    @MainActor
    private func scroll(_ steps: Int) {
        let webView = app.webViews.firstMatch
        for _ in 0 ..< steps {
            // Along the edge, so the drag never lands on a chart and raises its tooltip,
            // and without resting first, which would select text.
            let start = webView.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.78))
            let end = webView.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.29))
            start.press(forDuration: 0, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.3)
            sleep(2)
        }
    }

    @MainActor
    private func closeSheet() {
        let close = app.navigationBars.buttons["close-sheet"]
        if close.waitForExistence(timeout: 5) {
            close.tap()
            sleep(2)
        }
    }

    /// The whole screen, status bar included, between two ticks of the attack timer.
    @MainActor
    private func capture(_ name: String) {
        let fraction = Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1)
        Thread.sleep(forTimeInterval: 1.55 - fraction)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
