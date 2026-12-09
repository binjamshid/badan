import XCTest

/// Run with the BadanKnowledgeUITests scheme on a disposable, fresh iPhone simulator.
final class KnowledgeDeckFlowTests: XCTestCase {
    @MainActor
    func testSampleEvidenceSwipesAndSavedCardAfterRelaunch() {
        continueAfterFailure = false
        let app = launch()
        openDeck(in: app)
        let firstCardID = currentCard(in: app).identifier
        XCTAssertTrue(app.staticTexts["knowledgeDeck.bodyContext"].waitForExistence(timeout: 5))
        recordScreenshot("Badan sample card", in: app)

        currentCard(in: app).swipeLeft()
        let undo = button("undo", in: app)
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "A completed left swipe should make Undo available.")
        waitForCard(firstCardID, in: app, present: false)
        reveal(undo, in: app)
        undo.tap()
        waitForCard(firstCardID, in: app)

        let history = button("history", in: app)
        for _ in 0..<15 where !history.exists {
            let skip = button("skip", in: app)
            XCTAssertTrue(skip.waitForExistence(timeout: 3), "The seeded deck should contain an evidence card.")
            reveal(skip, in: app)
            skip.tap()
        }
        XCTAssertTrue(history.waitForExistence(timeout: 5), "Known sample data should yield a comparison.")
        reveal(history, in: app)
        history.tap()
        XCTAssertTrue(app.navigationBars["Evidence"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Sample records"].exists)
        XCTAssertTrue(app.staticTexts["Observations"].exists)
        XCTAssertTrue(app.staticTexts["What this may mean for you"].exists)
        XCTAssertTrue(app.staticTexts["What to look for"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["knowledgeDeck.relatedReading"].exists)
        recordScreenshot("Badan sample evidence", in: app)
        let close = button("closeHistory", in: app)
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()

        let evidenceCardID = currentCard(in: app).identifier
        currentCard(in: app).swipeRight()
        waitForCard(evidenceCardID, in: app, present: false)
        chooseMode("Saved", in: app)
        waitForCard(evidenceCardID, in: app)

        app.terminate()
        app.launch()
        openDeck(in: app)
        chooseMode("Saved", in: app)
        waitForCard(evidenceCardID, in: app)

        let remove = app.buttons["Remove from Saved"].firstMatch
        reveal(remove, in: app)
        remove.tap()
        waitForCard(evidenceCardID, in: app, present: false)
    }

    @MainActor
    func testTopicControlsAndRestoredPreference() {
        continueAfterFailure = false
        let app = launch()
        openDeck(in: app)
        button("topics", in: app).tap()
        XCTAssertTrue(app.navigationBars["Topics"].waitForExistence(timeout: 5))

        let movement = app.switches["knowledgeDeck.topic.movement"]
        XCTAssertTrue(movement.waitForExistence(timeout: 5))
        let oldValue = movement.value as? String ?? "1"
        let newValue = oldValue == "1" ? "0" : "1"
        setSwitch(movement, to: newValue, in: app)
        let medications = app.switches["knowledgeDeck.topic.medication"]
        XCTAssertTrue(medications.exists)
        XCTAssertEqual(medications.value as? String, "0", "Personal topics opt in individually.")
        setSwitch(medications, to: "1", in: app)
        app.navigationBars["Topics"].buttons["Done"].tap()

        let doseCard = app.staticTexts["Your sleep after a later dose log"]
        for _ in 0..<19 {
            if doseCard.exists { break }
            let showMore = button("showMore", in: app)
            if showMore.exists {
                showMore.tap()
                continue
            }
            let skip = button("skip", in: app)
            XCTAssertTrue(skip.waitForExistence(timeout: 3), "The seeded deck should contain the enabled dose card.")
            reveal(skip, in: app)
            skip.tap()
        }
        XCTAssertTrue(doseCard.waitForExistence(timeout: 5))
        let history = button("history", in: app)
        reveal(history, in: app)
        history.tap()
        XCTAssertTrue(app.navigationBars["Evidence"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Recorded 90–360 min later"].exists)
        XCTAssertTrue(app.staticTexts["Recorded near schedule"].exists)
        recordScreenshot("Badan tailored evidence", in: app)
        button("closeHistory", in: app).tap()

        button("topics", in: app).tap()
        XCTAssertTrue(medications.waitForExistence(timeout: 5))
        setSwitch(medications, to: "0", in: app)

        app.terminate()
        app.launch()
        openDeck(in: app)
        button("topics", in: app).tap()
        XCTAssertTrue(movement.waitForExistence(timeout: 5))
        XCTAssertEqual(movement.value as? String, newValue)
        setSwitch(movement, to: oldValue, in: app)
    }

    @MainActor
    func testArabicDeckAndButtonAlternatives() {
        continueAfterFailure = false
        let app = launch(language: "ar")
        openDeck(in: app, language: "ar")
        XCTAssertTrue(app.navigationBars["هل تعلم؟"].exists)
        chooseMode("المحفوظة", in: app)
        chooseMode("استكشف", in: app)

        let skip = button("skip", in: app)
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        XCTAssertEqual(skip.label, "تخطَّ")
        reveal(skip, in: app)
        skip.tap()
        let undo = button("undo", in: app)
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        reveal(undo, in: app)
        undo.tap()
    }

    @MainActor
    func testZShowMoreInterestsAndLocalChat() {
        continueAfterFailure = false
        let app = launch()
        openDeck(in: app)
        let showMore = button("showMore", in: app)
        for _ in 0..<5 {
            if showMore.exists { break }
            let skip = button("skip", in: app)
            XCTAssertTrue(skip.waitForExistence(timeout: 5))
            reveal(skip, in: app)
            skip.tap()
        }
        XCTAssertTrue(showMore.waitForExistence(timeout: 5))
        recordScreenshot("Badan Show more", in: app)
        showMore.tap()
        _ = currentCard(in: app)

        app.terminate()
        app.launch()
        openDeck(in: app)
        XCTAssertTrue(showMore.waitForExistence(timeout: 5), "Reopening should respect the day's starter budget.")

        button("topics", in: app).tap()
        let interests = app.descendants(matching: .any)["knowledgeDeck.interests"].firstMatch
        XCTAssertTrue(interests.waitForExistence(timeout: 5))
        interests.tap()
        let interest = app.buttons["knowledgeDeck.interest.sleep"]
        XCTAssertTrue(interest.waitForExistence(timeout: 5))
        reveal(interest, in: app)
        XCTAssertEqual(interest.value as? String, "Not selected")
        interest.tap()
        XCTAssertEqual(interest.value as? String, "Selected")
        recordScreenshot("Badan manual interests", in: app)
        app.navigationBars["Topics"].buttons["Done"].tap()

        button("topics", in: app).tap()
        XCTAssertTrue(interests.waitForExistence(timeout: 5))
        interests.tap()
        reveal(interest, in: app)
        XCTAssertEqual(interest.value as? String, "Selected")
        interest.tap()
        XCTAssertEqual(interest.value as? String, "Not selected")
        app.navigationBars["Topics"].buttons["Done"].tap()

        button("askBadan", in: app).tap()
        let sleepPrompt = app.buttons["localHealthChat.prompt.sleep"]
        XCTAssertTrue(sleepPrompt.waitForExistence(timeout: 5))
        reveal(sleepPrompt, in: app)
        sleepPrompt.tap()
        XCTAssertTrue(app.descendants(matching: .any)["localHealthChat.reply"].firstMatch.waitForExistence(timeout: 8))
        recordScreenshot("Badan local health chat", in: app)
    }

    @MainActor
    private func setSwitch(_ toggle: XCUIElement, to value: String, in app: XCUIApplication) {
        reveal(toggle, in: app)
        // The app reports the entire SwiftUI row as a switch. Tap the physical control
        // at the English row's trailing edge instead of synthesizing a tap on its label.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        let updated = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", value), object: toggle
        )
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 5), .completed)
    }

    @MainActor
    private func recordScreenshot(_ name: String, in app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func launch(language: String = "en") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["BADAN_LANG"] = language
        app.launchEnvironment["BADAN_SKIP_ONBOARDING"] = "1"
        app.launchEnvironment["BADAN_KNOWLEDGE_TEST_FIXTURE"] = "1"
        app.launch()
        return app
    }

    @MainActor
    private func openDeck(in app: XCUIApplication, language: String = "en") {
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 45), "The seeded app should reach the main tab bar.")
        let byID = tabBar.buttons["tab.insights"]
        let tab = byID.exists ? byID : tabBar.buttons[language == "ar" ? "ملاحظات" : "Insights"]
        XCTAssertTrue(tab.waitForExistence(timeout: 5))
        tab.tap()
        let entry = button("entry", in: app)
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()
        let title = language == "ar" ? "هل تعلم؟" : "Did you know?"
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
    }

    @MainActor
    private func chooseMode(_ name: String, in app: XCUIApplication) {
        let control = app.segmentedControls["knowledgeDeck.mode"]
        let segment = control.buttons[name]
        let target = segment.exists ? segment : app.buttons[name].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        target.tap()
    }

    @MainActor
    private func button(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons["knowledgeDeck." + name].firstMatch
    }

    @MainActor
    private func currentCard(in app: XCUIApplication) -> XCUIElement {
        let card = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "knowledgeDeck.card.")
        ).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        return card
    }

    @MainActor
    private func waitForCard(_ identifier: String, in app: XCUIApplication, present: Bool = true) {
        let card = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        if present {
            XCTAssertTrue(card.waitForExistence(timeout: 5), "Missing card \(identifier).")
        } else {
            let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: card)
            XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed, "Still showing \(identifier).")
        }
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<3 where !element.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(element.isHittable, "Control is not tappable: \(element).")
    }
}
