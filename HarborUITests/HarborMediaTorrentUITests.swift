import XCTest

@MainActor
final class HarborMediaTorrentUITests: HarborUITestCase {
    func testLocalMediaPreviewAndDownloadUseBundledRuntime() throws {
        launchHarbor()
        openAddSheet()

        let source = app.textFields["add-download.source"].firstMatch
        source.click()
        source.typeText(fixtureURL("/media/page").absoluteString)

        let tryMedia = app.buttons["add-download.try-as-media"].firstMatch
        XCTAssertTrue(tryMedia.waitForExistence(timeout: 5))
        tryMedia.click()
        let name = app.textFields["add.media.filename"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 90))
        XCTAssertTrue(name.placeholderValue?.contains("Harbor Synthetic Media") == true)
        name.click()
        name.typeText("Harbor 100%")
        app.descendants(matching: .any)["add.media.subtitles"].firstMatch.click()
        app.menuItems["English"].firstMatch.click()
        let submit = app.buttons["add-download.submit"].firstMatch
        XCTAssertTrue(submit.isEnabled)
        let existingDownloads = downloadReferences()
        submit.click()
        let download = waitForNewDownload(excluding: existingDownloads)
        waitForStatus("Completed", download: download, timeout: 120)
        let captions = downloadsURL.appendingPathComponent("Harbor 100%.en.vtt")
        XCTAssertTrue(try String(contentsOf: captions, encoding: .utf8).contains("Harbor test"))
        let mediaFile = try XCTUnwrap(
            FileManager.default.contentsOfDirectory(at: downloadsURL, includingPropertiesForKeys: nil)
                .first { $0.lastPathComponent == "Harbor 100%.mp4" }
        )
        XCTAssertEqual(
            try sha256(of: mediaFile),
            ProcessInfo.processInfo.environment["HARBOR_FIXTURE_MEDIA_SHA256"]
        )
    }

    func testRemoteTorrentPreviewSupportsPartialSelection() {
        launchHarbor()
        openAddSheet()

        let source = app.textFields["add-download.source"].firstMatch
        source.click()
        source.typeText(fixtureURL("/torrents/multi.torrent").absoluteString)
        let preview = app.buttons["add-download.preview"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        preview.click()

        let torrent = HarborTorrentPreviewPage(app: app)
        XCTAssertTrue(torrent.add.waitForExistence(timeout: 15))
        XCTAssertTrue(
            app.staticTexts.matching(
                NSPredicate(format: "label == %@ OR value == %@", "Harbor UI Fixture", "Harbor UI Fixture")
            ).firstMatch.exists
        )
        XCTAssertTrue(
            app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS '2 files' OR value CONTAINS '2 files'")
            ).firstMatch.exists
        )
        torrent.selectNone.click()
        XCTAssertFalse(torrent.add.isEnabled)
        torrent.selectAll.click()
        XCTAssertTrue(torrent.add.isEnabled)
    }

    func testMagnetPersistsAsPausedDownload() {
        guard let magnet = URL(string: "magnet:?xt=urn:btih:0000000000000000000000000000000000000000&dn=HarborUITestMagnet") else {
            return XCTFail("Invalid fixture magnet")
        }
        launchHarbor()
        let download = addLink(magnet, startImmediately: false)
        waitForStatus("Paused", download: download)
        XCTAssertTrue(app.staticTexts["HarborUITestMagnet"].exists)

        app.terminate()
        launchHarbor()
        waitForStatus("Paused", download: download)
        XCTAssertTrue(app.staticTexts["HarborUITestMagnet"].exists)
    }

    func testHTMLResponseOffersBrowserContinuation() {
        launchHarbor()
        let download = addLink(fixtureURL("/errors/html.bin"))
        waitForStatus("Browser Session Required", download: download, timeout: 30)
        selectDownload(named: "html.bin")
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 5))
        app.buttons["Continue"].click()
        let browser = HarborBrowserPage(app: app)
        XCTAssertTrue(browser.sheet.waitForExistence(timeout: 15))
        let fixtureDownloadLink = app.links["Download fixture"].firstMatch
        XCTAssertTrue(fixtureDownloadLink.waitForExistence(timeout: 15))
        fixtureDownloadLink.click()
        waitForStatus("Completed", download: download, timeout: 30)
        XCTAssertFalse(browser.sheet.waitForExistence(timeout: 2))
    }

    func testWebseedTorrentCompletesWithExpectedPayload() throws {
        launchHarbor()
        openAddSheet()
        addDownloadPage.source.click()
        addDownloadPage.source.typeText(fixtureURL("/torrents/webseed.torrent").absoluteString)
        addDownloadPage.preview.click()
        let torrent = HarborTorrentPreviewPage(app: app)
        XCTAssertTrue(torrent.add.waitForExistence(timeout: 15))
        let existingDownloads = downloadReferences()
        torrent.add.click()
        let download = waitForNewDownload(excluding: existingDownloads)
        waitForStatus("Completed", download: download, timeout: 60)
        let file = torrentDownloadsURL.appendingPathComponent("harbor-webseed.bin")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(
            try sha256(of: file),
            "c057102af0d868b2e267e418e9ccbdb821f265a8860d949d9ae2179963bd2cea"
        )
    }
}
