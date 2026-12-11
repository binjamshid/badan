import XCTest

/// Run with the BadanKnowledgeUITests scheme on a disposable, fresh iPhone simulator.
final class KnowledgeDeckFlowTests: XCTestCase {
    @MainActor
    func testAskBadanComparesSleepAndPulseOnSharedDates() {
        continueAfterFailure = false
        let app = launch()
        openDeck(in: app)
        button("askBadan", in: app).tap()
        let prompt = app.buttons["localHealthChat.prompt.compare"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        reveal(prompt, in: app)
        prompt.tap()
        let shared = app.staticTexts["knowledgeDeck.matchedComparison"].firstMatch
        XCTAssertTrue(shared.waitForExistence(timeout: 5))
        recordScreenshot("Badan shared readings", in: app)

        let question = app.descendants(matching: .any)["localHealthChat.question"].firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        question.tap()
        question.typeText("Show the shared dates")
        app.buttons["localHealthChat.send"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["knowledgeDeck.matchedDates"].firstMatch.waitForExistence(timeout: 8))
    }

    @MainActor
    func testAskBadanOpensEvidence() {
        continueAfterFailure = false
        let app = launch()
        openDeck(in: app)
        button("askBadan", in: app).tap()
        let sleepPrompt = app.buttons["localHealthChat.prompt.sleep"]
        XCTAssertTrue(sleepPrompt.waitForExistence(timeout: 5))
        reveal(sleepPrompt, in: app)
        sleepPrompt.tap()
        let evidence = app.buttons["localHealthChat.evidence"].firstMatch
        XCTAssertTrue(evidence.waitForExistence(timeout: 5))
        reveal(evidence, in: app)
        evidence.tap()
        XCTAssertTrue(app.navigationBars["Evidence"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["knowledgeDeck.evidenceTitle"].firstMatch.exists)
        recordScreenshot("Badan chat evidence", in: app)
    }

    @MainActor
    func testInsightsLandingDetailedViewAndRelatedEvidence() {
        continueAfterFailure = false
        let app = launch()
        openDeck(in: app)
        let detailedView = button("detailedView", in: app)
        XCTAssertTrue(detailedView.waitForExistence(timeout: 5))
        recordScreenshot("Badan Insights landing", in: app)
        detailedView.tap()
        XCTAssertTrue(app.navigationBars["Detailed insights"].waitForExistence(timeout: 5))

        app.tabBars.firstMatch.buttons["Today"].tap()
        openDeck(in: app)
        let history = button("history", in: app)
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        reveal(history, in: app)
        history.tap()
        let evidenceTitle = app.staticTexts["knowledgeDeck.evidenceTitle"].firstMatch
        XCTAssertTrue(evidenceTitle.waitForExistence(timeout: 5))
        let original = evidenceTitle.label
        let related = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "knowledgeDeck.connection.")
        ).firstMatch
        XCTAssertTrue(related.waitForExistence(timeout: 5))
        reveal(related, in: app)
        recordScreenshot("Badan related findings", in: app)
        related.tap()

        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", original), object: evidenceTitle)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
        app.navigationBars["Evidence"].buttons.firstMatch.tap()
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", original), object: evidenceTitle)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 5), .completed)
    }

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

        let movement = app.buttons["knowledgeDeck.topic.movement"]
        XCTAssertTrue(movement.waitForExistence(timeout: 5))
        let oldValue = movement.value as? String ?? "Selected"
        let newValue = oldValue == "Selected" ? "Not selected" : "Selected"
        setSelection(movement, to: newValue, in: app)
        let medications = app.buttons["knowledgeDeck.topic.medication"]
        XCTAssertTrue(medications.exists)
        XCTAssertEqual(medications.value as? String, "Not selected", "Personal topics opt in individually.")
        setSelection(medications, to: "Selected", in: app)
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
        setSelection(medications, to: "Not selected", in: app)

        app.terminate()
        app.launch()
        openDeck(in: app)
        button("topics", in: app).tap()
        XCTAssertTrue(movement.waitForExistence(timeout: 5))
        XCTAssertEqual(movement.value as? String, newValue)
        setSelection(movement, to: oldValue, in: app)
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
    private func setSelection(_ row: XCUIElement, to value: String, in app: XCUIApplication) {
        reveal(row, in: app)
        row.tap()
        let updated = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", value), object: row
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
