import XCTest

final class AppTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() { continueAfterFailure = false }

    private func launch(_ scenario: String = "ui", prepared: Bool = true, extra: [String] = []) {
        app.launchArguments = ["-HJReset", "-HJTestServer", "ws://localhost:8765/\(scenario)",
                               "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"] + (prepared ? ["-HJPrepared"] : []) + extra
        app.launch()
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func see(_ element: XCUIElement, _ seconds: Double = 8, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: seconds), "\(element)", line: line)
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    func testEinrichtung() {
        launch(prepared: false)
        see(app.staticTexts["Willkommen"])
        shot("01-willkommen")
        element("weiter").tap()
        see(element("feldSchluessel"))
        XCTAssertFalse(element("weiter").isEnabled)
        shot("02-schluessel")

        element("feldSchluessel").tap()
        element("feldSchluessel").typeText("falsch\n")
        see(element("schluesselHinweis"))
        XCTAssertTrue(element("schluesselHinweis").label.contains("passt nicht"))
        element("feldSchluessel").tap()
        let old = String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12)
        element("feldSchluessel").typeText(old + "richtig\n")
        see(element("schluesselDa"))
        app.swipeUp()
        app.switches["keineAbrechnung"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        shot("03-schluessel-fertig")
        XCTAssertTrue(element("weiter").isEnabled)
        element("weiter").tap()
        see(app.staticTexts["Gut zu wissen"])
        shot("04-datenschutz")
        if !element("fertig").isHittable { app.swipeUp() }
        element("fertig").tap()
        see(element("anrufen"))
        XCTAssertTrue(element("begruessung").label.contains("Jens"))
        shot("05-start")
    }

    func testGespraechVerlaufUndErinnerung() {
        launch()
        see(element("anrufen"))
        element("anrufen").tap()
        see(element("auflegen"))
        see(element("mitlesen"))
        shot("06-klara-spricht")
        let status = element("status")
        expectation(for: NSPredicate(format: "label CONTAINS 'hört dir zu'"), evaluatedWith: status)
        waitForExpectations(timeout: 8)
        shot("07-klara-hoert-zu")
        element("stumm").tap()
        shot("08-stumm")
        element("stumm").tap()
        element("lautsprecher").tap()
        XCTAssertTrue(app.staticTexts["Am Ohr"].waitForExistence(timeout: 3))
        expectation(for: NSPredicate(format: "label CONTAINS 'spricht'"), evaluatedWith: status)
        waitForExpectations(timeout: 15)
        see(element("dauer"))
        element("auflegen").tap()
        see(element("anrufen"))
        XCTAssertTrue(element("untertitel").label.contains("beendet"))
        shot("09-nach-dem-gespraech")

        element("verlauf").tap()
        see(app.staticTexts["Mir geht es gut, danke."])
        shot("10-verlauf")
        app.staticTexts["Mir geht es gut, danke."].tap()
        shot("11-gespraech-nachlesen")
        app.navigationBars.buttons.firstMatch.tap()
        see(element("verlaufFertig"))
        element("verlaufFertig").tap()

        element("einstellungen").tap()
        see(element("einstellungKI"))
        shot("12-einstellungen")
        if !element("erinnerungen").isHittable { app.swipeUp() }
        element("erinnerungen").tap()
        see(app.staticTexts["Jens trinkt morgens gern Kaffee."])
        shot("13-erinnerungen")
        app.buttons["Erinnerung löschen: Jens trinkt morgens gern Kaffee."].tap()
        see(app.staticTexts["Noch keine Erinnerungen"])
    }

    func testTechnikseite() {
        launch()
        element("einstellungen").tap()
        see(element("einstellungKI"))
        while !element("technik").isHittable { app.swipeUp() }
        element("technik").tap()
        see(element("schluesselDa"))
        shot("14-technik")
    }

    func testKontingentAufgebraucht() {
        launch("allesvoll")
        see(element("anrufen"))
        element("anrufen").tap()
        see(element("problem"))
        XCTAssertEqual(element("problem").label, "Für heute ist Schluss")
        shot("15-kontingent-leer")
        element("zurueck").tap()
        see(element("kontingent"))
        XCTAssertFalse(element("anrufen").isEnabled)
        XCTAssertTrue(element("kontingent").label.contains("geht es kostenlos weiter"))
        shot("16-start-gesperrt")
    }

    func testDunkelUndRiesigeSchrift() {
        launch(extra: ["-HJDark"])
        see(element("anrufen"))
        shot("17-start-dunkel")
        element("anrufen").tap()
        see(element("mitlesen"))
        shot("18-gespraech-dunkel")
        element("auflegen").tap()
        app.terminate()

        launch(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        see(element("anrufen"))
        shot("19-start-riesig")
        element("anrufen").tap()
        see(element("mitlesen"))
        shot("20-gespraech-riesig")
        XCTAssertTrue(element("auflegen").isHittable)
        element("auflegen").tap()
    }

    func testFolgtDemDunkelmodusDesIPhones() {
        XCUIDevice.shared.appearance = .dark
        defer { XCUIDevice.shared.appearance = .light }
        sleep(2)
        launch()
        see(element("einstellungen"))
        element("einstellungen").tap()
        see(element("einstellungKI"))
        shot("21-einstellungen-dunkel-automatisch")
    }
}
