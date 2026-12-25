import XCTest

extension XCUIApplication {
    /// iPad's floating tab bar on iOS 26 and later isn't a tab bar to XCUITest,
    /// only buttons.
    @MainActor
    func tabButton(_ title: String) -> XCUIElement {
        let inTabBar = tabBars.buttons[title]
        return inTabBar.exists ? inTabBar : buttons[title].firstMatch
    }
}
