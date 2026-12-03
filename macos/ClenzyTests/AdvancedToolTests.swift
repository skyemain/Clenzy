import XCTest
import SQLite3
@testable import Clenzy

final class AdvancedToolTests: XCTestCase {
    func testSelectiveCookieRemovalKeepsOtherDomains() throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        let url = fixture.home.appendingPathComponent("Cookies")
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &database), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(database, "CREATE TABLE cookies(host_key TEXT); INSERT INTO cookies VALUES ('example.org'),('keep.org'),('example.org');", nil,nil,nil), SQLITE_OK)
        sqlite3_close(database)
        let store = BrowserTraceStore(url: url, label: "Test", browser: "test")
        XCTAssertEqual(try TraceRows.query(store: store, search: "", remove: "example.org"), ["keep.org"])
    }

    func testMediaBrowserIncludesSmallUniqueImages() throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        _ = try fixture.write(relative: "Pictures/unique.jpg")
        _ = try fixture.write(relative: "Movies/short.mov")
        _ = try fixture.write(relative: "Documents/doc.txt")
        XCTAssertEqual(Set(StorageFinding.scan("Photos & videos", home: fixture.home).items.map { $0.url.lastPathComponent }), ["unique.jpg","short.mov"])
    }

    func testVendorFeedPrefersStableRelease() {
        let xml = "<rss xmlns:sparkle='urn:sparkle'><channel><item><sparkle:shortVersionString>2.1</sparkle:shortVersionString></item><item><sparkle:channel>beta</sparkle:channel><sparkle:shortVersionString>3</sparkle:shortVersionString></item></channel></rss>"
        XCTAssertEqual(VendorFeed.latest(Data(xml.utf8)), "2.1")
    }

    func testOverviewCountsOnlyExtraCopies() {
        let files = ["a", "b", "c"].map { StorageFinding(url: URL(fileURLWithPath: "/" + $0), bytes: 1000, duplicateHash: "same") }
        XCTAssertTrue(OverviewMetrics.summary("Duplicates", files).hasPrefix(ByteFormat.string(from: 2000)))
    }

    func testSuggestionsAndAdwareNamesUseLimitedMatching() {
        XCTAssertTrue(ShredChooser.suggested(URL(fileURLWithPath: "/Downloads/bank statement.pdf")))
        XCTAssertFalse(ShredChooser.suggested(URL(fileURLWithPath: "/Downloads/holiday.jpg")))
        XCTAssertEqual(AdwareReview.family("com.genieo.agent"), "genieo")
        XCTAssertNil(AdwareReview.family("com.example.notgenieo"))
    }

    func testSimilarPhotoBulkReviewKeepsLargestAndIgnoresSingletons() {
        let small = StorageFinding(url: URL(fileURLWithPath: "/small.jpg"), bytes: 10, group: "A")
        let large = StorageFinding(url: URL(fileURLWithPath: "/large.jpg"), bytes: 30, group: "A")
        let lone = StorageFinding(url: URL(fileURLWithPath: "/lone.jpg"), bytes: 40, group: "B")
        let groups = PhotoSimilarity.reviewGroups([small, lone, large])
        XCTAssertEqual(groups.map { $0.map(\.id) }, [[large.id, small.id]])
        XCTAssertEqual(groups.flatMap { $0.dropFirst().map(\.id) }, [small.id])
    }

    func testPhotosRequireNearMatchToGroupRepresentative() {
        XCTAssertEqual(PhotoSimilarity.clusters([0, 7, 15, UInt64.max]), [[0, 1]])
        XCTAssertEqual(PhotoSimilarity.clusters([0, 1, 7, UInt64.max], strict: true), [[0, 1]])
    }

    func testShredRejectsChangedFilesAndHardLinks() throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        let url = try fixture.write(relative: "document").resolvingSymlinksInPath()
        let item = try XCTUnwrap(ShredFile(url))
        try Data([1, 2]).write(to: url)
        XCTAssertFalse(item.erase())
        let alias = url.deletingLastPathComponent().appendingPathComponent("alias")
        try FileManager.default.linkItem(at: url, to: alias)
        XCTAssertNil(ShredFile(url))
        try FileManager.default.removeItem(at: alias)
        XCTAssertTrue(try XCTUnwrap(ShredFile(url)).erase())
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testKnownIdentityScanWithHarmlessFixture() throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        let file = try fixture.write(relative: "Downloads/example", bytes: 120)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        let digest = try XCTUnwrap(KnownExecutableScan.digest(file))
        let rules = [["Description": "Fixture", "Matches": [["MatchType": "Match", "Identity": digest]]]]
        let data = try PropertyListSerialization.data(fromPropertyList: rules, format: .binary, options: 0)
        let result = KnownExecutableScan.run(roots: [file.deletingLastPathComponent()], rules: try KnownExecutableScan.identities(data))
        XCTAssertEqual(result.hits.map(\.digest), [digest])
        XCTAssertEqual(result.checked, 1)
    }

    func testExactDuplicatesStayGroupedAndSingletonsAreOmitted() throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        _ = try fixture.write(relative: "Downloads/a", bytes: 100)
        _ = try fixture.write(relative: "Documents/b", bytes: 100)
        let different = try fixture.write(relative: "Documents/c", bytes: 100)
        try Data(repeating: 2, count: 100).write(to: different)
        let items = StorageFinding.scan("Duplicates", home: fixture.home).items
        XCTAssertEqual(Set(items.map { $0.url.lastPathComponent }), ["a", "b"])
        XCTAssertEqual(Set(items.compactMap(\.group)).count, 1)
    }

    func testPrivacyScopesStoreDiscoveryToBrowserProfiles() throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        _ = try fixture.write(relative: "Library/Application Support/Google/Chrome/Profile 1/History")
        _ = try fixture.write(relative: "Library/Application Support/Google/Chrome/Unrelated/History")
        _ = try fixture.write(relative: "Library/Safari/History.db")
        let stores = BrowserTraceStore.find(home: fixture.home)
        XCTAssertEqual(stores.count, 2)
        XCTAssertEqual(Set(stores.map(\.browser)), ["com.apple.Safari", "com.google.Chrome"])
    }

    func testStorageMapAndOldFileReviewRespectExclusions() throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        let file = try fixture.write(relative: "Documents/old.mov", bytes: 1_000_001, age: -400 * 86400)
        let hidden = try fixture.write(relative: "Documents/skip.mov", bytes: 1_000_002, age: -400 * 86400)
        let results = StorageFinding.scan("Large files", exclusions: [hidden.path], home: fixture.home)
        XCTAssertEqual(results.items.map { $0.url.resolvingSymlinksInPath() }, [file.resolvingSymlinksInPath()])
        let map = StorageFinding.scan("Storage map", folder: file.deletingLastPathComponent(), exclusions: [hidden.path], home: fixture.home)
        XCTAssertEqual(map.items.map(\.bytes), [1_000_001])
    }
}
