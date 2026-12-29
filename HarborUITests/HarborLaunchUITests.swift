import XCTest

@MainActor
final class HarborLaunchUITests: HarborUITestCase {
    func testLaunchAndAddSheet() {
        launchHarbor()

        XCTAssertEqual(app.windows.count, 1, "Harbor must open one window during UI tests")
        XCTAssertTrue(app.staticTexts["No Downloads Yet"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["toolbar.new-download"].exists)

        app.typeKey("n", modifierFlags: [.command])
        XCTAssertTrue(addDownloadPage.sheet.waitForExistence(timeout: 5))
        XCTAssertEqual(app.windows.count, 1)
        let sourceMode = app.descendants(matching: .any)["add-download.source-mode"].firstMatch
        XCTAssertTrue(sourceMode.waitForExistence(timeout: 5))
        XCTAssertEqual(sourceMode.frame.midX, addDownloadPage.sheet.frame.midX, accuracy: 2)
        XCTAssertTrue(app.textFields["add-download.source"].exists)
        XCTAssertTrue(app.buttons["add-download.submit"].exists)
        app.buttons["add-download.cancel"].click()
        XCTAssertFalse(addDownloadPage.sheet.waitForExistence(timeout: 1))
    }

    func testDragQueuedDownloadInAllDownloads() throws {
        let folder = applicationSupportURL.appendingPathComponent("Harbor", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let now = Date.now.timeIntervalSinceReferenceDate
        let records = ["first", "paused", "second"].enumerated().map { index, name in
            var record: [String: Any] = [
                "id": UUID().uuidString, "sourceURL": fixtureURL("/\(name).bin").absoluteString,
                "destinationFolderPath": downloadsURL.path, "createdAt": now + Double(index),
                "status": name == "paused" ? "paused" : "queued"
            ]
            if name != "paused" { record["scheduledStart"] = now + 3600 }
            return record
        }
        try JSONSerialization.data(withJSONObject: records).write(to: folder.appendingPathComponent("downloads.json"))
        launchHarbor()

        let names = app.outlines["downloads.table"].staticTexts
        let first = names["first.bin"]
        let second = names["second.bin"]
        let paused = names["paused.bin"]
        XCTAssertTrue(second.waitForExistence(timeout: 15))
        XCTAssertLessThan(first.frame.midY, paused.frame.midY)
        let start = second.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
        start.click(forDuration: 0.4, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.5)
        let reordered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated { second.frame.midY < first.frame.midY }
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [reordered], timeout: 4), .completed)
        XCTAssertLessThan(second.frame.midY, paused.frame.midY)
        XCTAssertLessThan(paused.frame.midY, first.frame.midY)
    }

    func testBatchEntryShowsReadyDuplicateAndUnsupportedCounts() {
        launchHarbor()
        openAddSheet()

        let source = app.textFields["add-download.source"].firstMatch
        source.click()
        source.typeText(fixtureURL("/direct/small.bin").absoluteString)
        source.typeKey(.return, modifierFlags: [.option])
        source.typeText("not-a-link")
        source.typeKey(.return, modifierFlags: [.option])
        source.typeText(fixtureURL("/direct/small.bin").absoluteString)

        let ready = app.staticTexts.matching(
            NSPredicate(format: "label ==[c] 'Ready' OR value ==[c] 'Ready'")
        ).firstMatch
        let duplicate = app.staticTexts.matching(
            NSPredicate(format: "label ==[c] 'Duplicate' OR value ==[c] 'Duplicate'")
        ).firstMatch
        let skipped = app.staticTexts.matching(
            NSPredicate(format: "label ==[c] 'Skipped' OR value ==[c] 'Skipped'")
        ).firstMatch

        XCTAssertTrue(ready.waitForExistence(timeout: 5))
        XCTAssertTrue(duplicate.waitForExistence(timeout: 5))
        XCTAssertTrue(skipped.waitForExistence(timeout: 5))
    }
}
