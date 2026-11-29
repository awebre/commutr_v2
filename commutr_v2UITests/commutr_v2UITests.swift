//
//  commutr_v2UITests.swift
//  commutr_v2UITests
//
//  Created by Austin Webre on 11/14/23.
//

import XCTest

final class commutr_v2UITests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    func testExample() throws {
        // UI tests must launch the application that they test.
        let app = XCUIApplication()
        app.launch()

        // Use XCTAssert and related functions to verify your tests produce the correct results.
    }

    func testVehicleChartsReflectSavedFillUp() {
        let app = XCUIApplication()
        app.launchArguments.append("-inMemoryStore")
        app.launch()

        app.buttons["Add Vehicle"].tap()
        app.textFields["Make"].tap()
        app.textFields["Make"].typeText("Honda")
        app.buttons["Save"].tap()
        app.tabBars.buttons["Home"].tap()

        let tabs = app.tabBars
        tabs.buttons["Charts"].tap()
        XCTAssertTrue(app.staticTexts["No fill-ups yet"].exists)
        let addMarker = app.navigationBars.buttons["Add marker"]
        XCTAssertFalse(app.buttons["Saved markers"].exists)
        addMarker.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Event date")).firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        app.textFields["Marker label"].tap()
        app.textFields["Marker label"].typeText("Route changed")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["No fill-ups yet"].exists)
        addMarker.tap()
        XCTAssertTrue(app.navigationBars["Add marker"].waitForExistence(timeout: 5))
        app.buttons["Close"].tap()
        app.buttons["Saved markers"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Route changed")).firstMatch.tap()
        app.buttons["Remove marker"].tap()
        app.buttons["Remove"].tap()
        tabs.buttons["Home"].tap()
        app.buttons["Add Fill Up"].tap()
        for (placeholder, value) in [("450.25", "300"), ("$2.89", "3"), ("16.739", "10")] {
            let field = app.textFields[placeholder]
            field.tap()
            field.typeText(value)
        }
        app.buttons["Save"].tap()
        tabs.buttons["Charts"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "30 MPG")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "$3.000/gal")).firstMatch.exists)
        let marker = app.buttons["marker-Fuel economy · MPG"]
        marker.tap()
        let markerLabel = app.textFields["Marker label"]
        let iconPicker = app.buttons["choose-marker-icon"]
        iconPicker.tap()
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("oil change")
        app.buttons["marker-icon-oilcan"].tap()
        XCTAssertTrue(iconPicker.waitForExistence(timeout: 5))
        XCTAssertEqual(iconPicker.value as? String, "Oil change")
        XCTAssertLessThanOrEqual(iconPicker.frame.height, 72)
        markerLabel.tap()
        markerLabel.typeText("Oil change")
        app.buttons["Save"].tap()
        let pill = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "marker-pill-Fuel economy")).firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 5))
        XCTAssertEqual(pill.label, "Oil change")
        XCTAssertTrue(pill.isHittable)
        XCTAssertTrue(app.frame.contains(pill.frame))
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Chart marker at the end of the range"
        capture.lifetime = .keepAlways
        add(capture)
        pill.tap()
        XCTAssertTrue(iconPicker.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(iconPicker.frame.height, 72)
        iconPicker.tap()
        XCTAssertTrue(app.buttons["marker-icon-oilcan"].isSelected)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let editor = XCTAttachment(screenshot: app.screenshot())
        editor.name = "Oil change marker editor"
        editor.lifetime = .keepAlways
        add(editor)
        XCTAssertTrue(app.staticTexts["Before and after"].exists || app.staticTexts["BEFORE AND AFTER"].exists)
        app.buttons["Remove marker"].tap()
        app.buttons["Remove"].tap()
        XCTAssertTrue(marker.wait(for: \.label, toEqual: "Add marker", timeout: 5))
        let costComparison = app.buttons["compare-years-Cost per mile · ¢/mi"]
        for _ in 0..<5 {
            if costComparison.isHittable { break }
            app.swipeUp()
        }
        costComparison.tap()
        XCTAssertTrue(app.navigationBars["Seasonal cost per mile"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "10 ¢/mi", "1 fill-up")
        ).firstMatch.exists)
        app.navigationBars["Seasonal cost per mile"].buttons.element(boundBy: 0).tap()
        let recordedCosts = app.staticTexts["Recorded ownership costs"]
        for _ in 0..<4 where !recordedCosts.isHittable { app.swipeUp() }
        XCTAssertTrue(recordedCosts.isHittable)
        XCTAssertTrue(app.staticTexts["Spent in range $30.00"].exists)
        tabs.buttons["Home"].tap()
        for (stat, chart, title, value) in [
            ("Range", "Range · mi", "Seasonal range", "300 mi"),
            ("Cost per tank", "Cost per tank · $", "Seasonal cost per tank", "$30.00"),
            ("Pump price", "Pump price · $/gal", "Seasonal pump price", "$3.000/gal"),
            ("Fuel economy", "Fuel economy · MPG", "Seasonal MPG", "30 MPG")
        ] {
            app.buttons["home-stat-\(stat)"].tap()
            XCTAssertTrue(tabs.buttons["Charts"].isSelected)
            XCTAssertTrue(app.staticTexts[chart].isHittable)
            app.buttons["compare-years-\(chart)"].tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
            XCTAssertTrue(app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", value, "1 fill-up")
            ).firstMatch.exists)
            app.navigationBars[title].buttons.element(boundBy: 0).tap()
            app.buttons["Back to Home"].tap()
            XCTAssertTrue(tabs.buttons["Home"].isSelected)
        }
        tabs.buttons["Charts"].tap()
        XCTAssertFalse(app.buttons["Back to Home"].exists)
        tabs.buttons["Home"].tap()
        app.buttons["See all"].tap()
        XCTAssertTrue(app.navigationBars["Fill-up history"].exists)
    }

    func testSuggestedQuestionSubmitsForCurrentVehicle() {
        let app = XCUIApplication()
        app.launchArguments.append("-inMemoryStore")
        app.launch()
        app.buttons["Add Vehicle"].tap()
        app.textFields["Make"].tap()
        app.textFields["Make"].typeText("Honda")
        app.buttons["Save"].tap()
        app.tabBars.buttons["Home"].tap()
        app.buttons["Ask Daily Commutr"].tap()
        let sample = app.buttons["What was my last fill-up?"]
        XCTAssertTrue(sample.waitForExistence(timeout: 5))
        sample.tap()
        let sent = app.staticTexts["chatQuestion"]
        XCTAssertTrue(sent.waitForExistence(timeout: 3))
        XCTAssertEqual(sent.label, "What was my last fill-up?")
        XCTAssertFalse(sample.exists)
        XCTAssertFalse(app.tabBars.buttons["Home"].isHittable)
        let reply = app.staticTexts.matching(NSPredicate(format: "label IN %@", [
            "No fill-up recorded for that period.",
            "Apple Intelligence couldn’t finish this question. Try again.",
            "Apple Intelligence is unavailable on this device. Check Apple Intelligence in Settings and try again."
        ])).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 45))
        XCTAssertTrue(sent.exists)
        let composer = app.descendants(matching: .any).matching(identifier: "chatComposer").firstMatch
        composer.tap()
        let followUp = "What did I spend for the last 3 months?"
        composer.typeText(followUp)
        app.buttons["Send"].tap()
        let messages = app.staticTexts.matching(identifier: "chatQuestion")
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages.element(boundBy: 0).label, "What was my last fill-up?")
        XCTAssertEqual(messages.element(boundBy: 1).label, followUp)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 5))
    }

    func testOpeningIndexedFillUpShowsItsVehicleAndPurchase() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-inMemoryStore")
        app.launch()
        app.buttons["Add Vehicle"].tap()
        app.textFields["Make"].tap()
        app.textFields["Make"].typeText("Honda")
        app.buttons["Save"].tap()
        app.tabBars.buttons["Home"].tap()
        app.buttons["Add Fill Up"].tap()
        for (placeholder, value) in [("450.25", "300"), ("$2.89", "3"), ("16.739", "10")] {
            let field = app.textFields[placeholder]
            field.tap()
            field.typeText(value)
        }
        app.buttons["Save"].tap()
        let prefix = "fill-up-mpg-"
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let id = try XCTUnwrap(UUID(uuidString: String(row.identifier.dropFirst(prefix.count))))
        app.tabBars.buttons["Charts"].tap()
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "dailycommutr://fill-up/\(id.uuidString)")))
        XCTAssertTrue(app.navigationBars["Fill-up"].waitForExistence(timeout: 5))
        for value in ["Honda", "$30.00"] {
            let field = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value == %@", value, value)).firstMatch
            XCTAssertTrue(field.exists, app.debugDescription)
        }
        app.buttons["Close"].tap()
        XCTAssertTrue(app.tabBars.buttons["Charts"].isSelected)
    }

    func testChatVehiclePickerSwitchesBetweenAllAndOneVehicle() {
        let app = XCUIApplication()
        app.launchArguments.append("-inMemoryStore")
        app.launch()
        let tabs = app.tabBars
        for make in ["Honda", "Mazda"] {
            tabs.buttons["Vehicles"].tap()
            app.buttons["Add Vehicle"].tap()
            let makeField = app.textFields["Make"]
            makeField.tap()
            makeField.typeText(make)
            app.buttons["Save"].tap()
        }
        tabs.buttons["Home"].tap()
        app.buttons["Ask Daily Commutr"].tap()
        let scope = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Vehicle scope, ")).firstMatch
        XCTAssertTrue(scope.waitForExistence(timeout: 5))
        scope.tap()
        app.buttons["All active vehicles"].tap()
        XCTAssertEqual(scope.label, "Vehicle scope, All active vehicles")
        scope.tap()
        app.buttons["Mazda"].tap()
        XCTAssertEqual(scope.label, "Vehicle scope, Mazda")
    }

    func testServiceHistoryIsIndependentOfActiveVehicleAndChartVisibility() {
        let app = XCUIApplication()
        app.launchArguments.append("-inMemoryStore")
        app.launch()
        let tabs = app.tabBars
        tabs.buttons["Vehicles"].tap()
        for make in ["Honda", "Mazda"] {
            app.buttons["Add Vehicle"].tap()
            let field = app.textFields["Make"]
            field.tap()
            field.typeText(make)
            if make == "Honda" { app.switches["Primary"].coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap() }
            app.buttons["Save"].tap()
            tabs.buttons["Vehicles"].tap()
        }
        app.buttons.containing(.staticText, identifier: " Mazda ").firstMatch.tap()
        app.buttons["ownership-cost-summary"].tap()
        XCTAssertTrue(app.navigationBars["Ownership costs"].waitForExistence(timeout: 5))
        app.buttons["Tracking from first entry"].tap()
        XCTAssertTrue(app.switches["Use a starting date"].exists)
        app.buttons["Done"].tap()
        app.navigationBars["Ownership costs"].buttons.element(boundBy: 0).tap()
        app.buttons["Add service visit"].tap()
        app.buttons["Import service sheets"].tap()
        XCTAssertTrue(app.buttons["Choose page photos"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        app.buttons["choose-service-shop"].tap()
        let shop = app.textFields["Shop name or city"]
        shop.tap()
        shop.typeText("Oak Street Auto")
        app.buttons["Use “Oak Street Auto”"].tap()
        app.buttons["Save"].tap()
        let visit = app.buttons.containing(.staticText, identifier: "Oak Street Auto").firstMatch
        XCTAssertTrue(visit.waitForExistence(timeout: 5))
        visit.tap()
        XCTAssertEqual(app.switches["Show on charts"].value as? String, "0")
        app.switches["Show on charts"].coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(app.switches["Show on charts"].value as? String, "1")
        tabs.buttons["Home"].tap()
        XCTAssertTrue(app.navigationBars.firstMatch.identifier.contains("Honda"), app.navigationBars.debugDescription)
        tabs.buttons["Charts"].tap()
        XCTAssertFalse(app.buttons["Saved markers"].exists)
        tabs.buttons["Vehicles"].tap()
        app.switches["Show on charts"].coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(visit.exists)
        app.buttons["Add service visit"].tap()
        app.buttons["choose-service-shop"].tap()
        app.buttons["Oak Street Auto"].tap()
        XCTAssertTrue(app.buttons["choose-service-shop"].label.contains("Oak Street Auto"))
    }

    func testConvertSavedMarkerToServiceVisitAndHideIt() {
        let app = XCUIApplication()
        app.launchArguments.append("-inMemoryStore")
        app.launch()
        app.buttons["Add Vehicle"].tap()
        app.textFields["Make"].tap()
        app.textFields["Make"].typeText("Honda")
        app.buttons["Save"].tap()
        let tabs = app.tabBars
        tabs.buttons["Charts"].tap()
        app.navigationBars.buttons["Add marker"].tap()
        app.textFields["Marker label"].tap()
        app.textFields["Marker label"].typeText("Oil change")
        app.buttons["Save"].tap()
        let saved = app.buttons["Saved markers"]
        saved.tap()
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Oil change")).firstMatch
        entry.tap()
        app.buttons["Add service details"].tap()
        app.buttons["Save"].tap()
        saved.tap()
        entry.tap()
        XCTAssertTrue(app.navigationBars["Oil change"].waitForExistence(timeout: 5))
        app.switches["Show on charts"].coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        app.buttons["Close"].tap()
        XCTAssertFalse(saved.exists)
        tabs.buttons["Vehicles"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Honda")).firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Oil change")).firstMatch.exists)
    }

    func testBackupFilesActions() {
        let app = XCUIApplication()
        app.launchArguments.append("-inMemoryStore")
        app.launch()
        app.tabBars.buttons["Vehicles"].tap()
        app.buttons["Back Up & Restore"].tap()
        XCTAssertTrue(app.navigationBars["Back Up & Restore"].exists)
        app.buttons["Save Backup to Files"].tap()
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 10))
        let filename = "Backup UI " + UUID().uuidString.prefix(8)
        let field = app.textFields.firstMatch
        field.tap()
        field.typeText(String(filename))
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Backup saved.")).firstMatch.waitForExistence(timeout: 10))
        app.buttons["Restore from File"].tap()
        let file = app.cells.matching(NSPredicate(format: "label CONTAINS %@", String(filename))).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 10), app.debugDescription)
        file.tap()
        XCTAssertTrue(app.navigationBars["Review Restore"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Everything in this backup is already here."].exists)
    }

    func testHomeResumesDraftWithSavedDistance() {
        let app = XCUIApplication()
        app.launchArguments.append("-inMemoryStore")
        app.launch()
        app.buttons["Add Vehicle"].tap()
        app.textFields["Make"].tap()
        app.textFields["Make"].typeText("Honda")
        app.buttons["Save"].tap()
        app.tabBars.buttons["Home"].tap()
        app.buttons["Add Fill Up"].tap()
        let distance = app.textFields["450.25"]
        distance.tap()
        distance.typeText("312")
        app.buttons["Close"].tap()
        app.buttons["Keep Draft"].tap()

        let draft = app.buttons["resume-home-draft"]
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        XCTAssertTrue(draft.label.contains("312 mi"))
        draft.tap()
        XCTAssertEqual(distance.value as? String, "312")
        app.buttons["Close"].tap()
        app.buttons["Discard Draft"].tap()
        XCTAssertTrue(draft.waitForNonExistence(timeout: 5))
    }

    func testLaunchPerformance() throws {
        if #available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 7.0, *) {
            // This measures how long it takes to launch your application.
            measure(metrics: [XCTApplicationLaunchMetric()]) {
                XCUIApplication().launch()
            }
        }
    }
}
