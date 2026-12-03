import XCTest
import AppKit
@testable import Clenzy

final class CleaningEngineTests: XCTestCase {
    func testTrashRoundTripAndDestinationConflict() throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        let store = RemovalHistory(directory: fixture.root.appendingPathComponent("journal"))
        let original = try fixture.write(relative: "photo-\(UUID()).png").resolvingSymlinksInPath()
        let batch = RemovalBatch(title: "Test cleanup")
        let moved = try store.move(original, batch: batch)
        defer { try? FileManager.default.removeItem(at: moved.trashed) }
        XCTAssertEqual(try store.load().first?.batch, batch)
        try Data([2]).write(to: original)
        XCTAssertThrowsError(try store.restore(moved))
        XCTAssertEqual(try Data(contentsOf: original), Data([2]))
        try FileManager.default.removeItem(at: original)
        try store.restore(moved)
        XCTAssertEqual(try Data(contentsOf: original).count, 32)
        XCTAssertTrue(try store.load().isEmpty)
    }

    func testAgeAndReviewOnlyBytesStayOutsideEligibleTotal() async throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        _ = try fixture.write(relative: "Library/Caches/Homebrew/downloads/old", bytes: 8)
        _ = try fixture.write(relative: "Library/Caches/Homebrew/downloads/recent", bytes: 17, age: -2)
        _ = try fixture.write(relative: "Library/Caches/Homebrew/other", bytes: 23)
        let request = CleanRequest(mode: .manual, dryRun: true, categories: EnabledCategories(), exclusions: [], allowBrowserQuit: false, emptyTrashConfirmed: false)
        let rows = try await CleaningEngine(locations: fixture.locations).scan(request, includeCacheInventory: true, reviewFiles: true)
        let downloads = try XCTUnwrap(rows.first { $0.sourcePath?.hasSuffix("/Homebrew/downloads") == true })
        XCTAssertEqual(downloads.byteCount, 8)
        XCTAssertEqual(downloads.recentBytes, 17)
        XCTAssertEqual(rows.first { $0.id == "cache-inventory-Homebrew" }?.byteCount, 23)
    }

    func testReviewedCleanupRechecksIdentityAndIncludesFilesBeyondSample() async throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        let files = try (0..<25).map { try fixture.write(relative: "Library/Caches/com.apple.helpd/file-\($0)") }
        let engine = CleaningEngine(locations: fixture.locations)
        var request = CleanRequest(mode: .manual, dryRun: false, categories: EnabledCategories(), exclusions: [], allowBrowserQuit: false, emptyTrashConfirmed: false)
        let scan = try await engine.scan(request, reviewFiles: true)
        let cache = try XCTUnwrap(scan.first { $0.id == "user-cache-0" })
        XCTAssertEqual(cache.reviewedFiles.count, 25)
        request.selectedModuleIDs = [cache.id]
        let selected = cache.reviewedFiles.filter { $0.path == ProtectedPaths.standardized(files[0]) || $0.path == ProtectedPaths.standardized(files[24]) }
        request.reviewedFiles = Dictionary(uniqueKeysWithValues: selected.map { ($0.path, $0) })
        try Data([1, 2, 3]).write(to: files[0], options: .atomic)
        let result = try await engine.clean(request)
        XCTAssertEqual(result.deletedCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: files[0].path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: files[1].path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: files[24].path))
    }

    func testTrashRequiresConfirmationAndIncludesHiddenFilesWhenConfirmed() async throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        let file = try fixture.write(relative: ".Trash/.hidden", bytes: 23)
        var categories = EnabledCategories()
        categories.emptyTrash = true
        let engine = CleaningEngine(locations: fixture.locations)
        let no = CleanRequest(mode: .manual, dryRun: false, categories: categories, exclusions: [], allowBrowserQuit: false, emptyTrashConfirmed: false)
        _ = try await engine.clean(no)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        var yes = no
        yes.emptyTrashConfirmed = true
        let result = try await engine.clean(yes)
        XCTAssertEqual(result.deletedBytes, 23)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testLoginCleanDoesNotEmptyTrashOrTouchXcode() async throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        let trash = try fixture.write(relative: ".Trash/gone.txt", bytes: 24, age: -86_400 * 10)
        let derived = try fixture.write(relative: "Library/Developer/Xcode/DerivedData/App/Build/a.o", bytes: 24, age: -86_400 * 10)
        let temp = try fixture.write(relative: "old.tmp", bytes: 18, age: -86_400 * 3, in: fixture.temporary)
        var categories = EnabledCategories()
        categories.emptyTrash = true
        categories.xcodeDerivedData = true
        categories.userCaches = false
        categories.diagnosticReports = false
        categories.chrome = false
        categories.edge = false
        categories.safari = false
        let engine = CleaningEngine(locations: fixture.locations)
        let result = try await engine.clean(CleanRequest(mode: .login, dryRun: false, categories: categories, exclusions: [], allowBrowserQuit: true, emptyTrashConfirmed: true))
        XCTAssertTrue(FileManager.default.fileExists(atPath: trash.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: derived.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: temp.path))
        XCTAssertFalse(result.modules.contains { $0.estimate.id == "trash" || $0.estimate.id == "xcode" })
    }

    func testASecondCleanIsRefusedWhileOneIsRunning() async throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        let engine = CleaningEngine(locations: fixture.locations, applications: SlowApplications())
        let request = CleanRequest(mode: .manual, dryRun: true, categories: EnabledCategories(), exclusions: [], allowBrowserQuit: false, emptyTrashConfirmed: false)
        let first = Task { try await engine.clean(request) }
        try await Task.sleep(nanoseconds: 50_000_000)
        do {
            _ = try await engine.clean(request)
            XCTFail("The second clean should have been refused.")
        } catch CleanEngineError.alreadyRunning {
        }
        _ = try await first.value
    }

    func testSelectedCleanupGroupsLeaveOtherEligibleFilesAlone() async throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        let cache = try fixture.write(relative: "Library/Caches/com.apple.helpd/file", bytes: 35)
        let temporary = try fixture.write(relative: "old.tmp", bytes: 25, age: -172_800, in: fixture.temporary)
        let request = CleanRequest(mode: .manual, dryRun: false, categories: EnabledCategories(), exclusions: [],
                                   allowBrowserQuit: false, emptyTrashConfirmed: false, selectedModuleIDs: ["temp"])
        let result = try await CleaningEngine(locations: fixture.locations).clean(request)
        XCTAssertEqual(result.modules.map { $0.estimate.id }, ["temp"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: temporary.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
    }

    func testDiscoveredFilesAreNotDoubleCountedAcrossBrowsers() async throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        try fixture.write(relative: "Library/Application Support/Google/Chrome/Default/Cache/data_0", bytes: 100, age: 0)
        var categories = EnabledCategories()
        categories.temporaryFiles = false
        categories.userCaches = false
        categories.diagnosticReports = false
        categories.edge = false
        categories.safari = false
        let engine = CleaningEngine(locations: fixture.locations)
        let estimates = try await engine.scan(CleanRequest(mode: .manual, dryRun: true, categories: categories, exclusions: [], allowBrowserQuit: false, emptyTrashConfirmed: false))
        let chrome = estimates.filter { $0.id == "chrome" }
        XCTAssertEqual(chrome.count, 1)
        XCTAssertEqual(chrome[0].byteCount, 100)
    }
}

final class LoginAndSettingsTests: XCTestCase {
    @MainActor
    func testCleanAtLoginTurnsOnTheLoginItem() throws {
        let store = MemoryPreferenceStore()
        let login = FakeLoginItems()
        let settings = SettingsViewModel(store: store, loginItems: login)
        settings.update { $0.cleanAtLogin = true }
        XCTAssertTrue(settings.preferences.startAtLogin)
        XCTAssertTrue(login.enabled)
        settings.update { $0.startAtLogin = false }
        XCTAssertFalse(settings.preferences.cleanAtLogin)
        XCTAssertFalse(login.enabled)
    }

    @MainActor
    func testMenuBarAndOtherSettingsDoNotTouchTheLoginItem() {
        let login = FakeLoginItems()
        let settings = SettingsViewModel(store: MemoryPreferenceStore(), loginItems: login)
        let statusAfterInit = login.statusCalls
        let writesAfterInit = login.setCalls
        settings.setMenuBarVisible(true)
        settings.setMenuBarVisible(true)
        settings.update { $0.cleanTemporaryFiles = false }
        XCTAssertTrue(settings.preferences.showMenuBarIcon)
        XCTAssertEqual(login.statusCalls, statusAfterInit)
        XCTAssertEqual(login.setCalls, writesAfterInit)
    }

    @MainActor
    func testPreferencesRoundTrip() throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        let store = JSONPreferenceStore(fileURL: fixture.root.appendingPathComponent("settings.json"))
        var original = CleaningPreferences()
        original.cleanChrome = false
        original.excludedPaths = ["/tmp/keep"]
        try store.save(original)
        XCTAssertEqual(store.load(), original)
    }

    @MainActor
    func testCancellingTheLoginCountdownDeletesNothing() async throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        let file = try fixture.write(relative: "old.tmp", bytes: 9, age: -86_400 * 3, in: fixture.temporary)
        let box = CancelBox()
        let settings = SettingsViewModel(store: MemoryPreferenceStore(), loginItems: FakeLoginItems())
        let model = MainViewModel(
            settings: settings,
            engine: CleaningEngine(locations: fixture.locations),
            history: HistoryStore(fileURL: fixture.root.appendingPathComponent("history.json")),
            sleep: { _ in box.model?.cancel() },
            closeApp: {},
            loginLaunchDetector: { false }
        )
        box.model = model
        model.onAppear(arguments: ["--login-clean"])
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertNotEqual(model.phase, .completed)
    }
}

final class CancelBox: @unchecked Sendable {
    @MainActor var model: MainViewModel?
}

final class FakeLoginItems: LoginItemRegistering, @unchecked Sendable {
    var enabled = false
    var statusCalls = 0
    var setCalls = 0
    func status() -> LoginItemState {
        statusCalls += 1
        return enabled ? .enabled : .notRegistered
    }
    func setEnabled(_ enabled: Bool) throws {
        setCalls += 1
        self.enabled = enabled
    }
}

final class PermissionAndHistoryTests: XCTestCase {
    func testPermissionDenialIsReported() throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        let folder = fixture.home.appendingPathComponent("Library/Caches/com.apple.Safari/fsCachedData")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        chmod(folder.path, 0)
        defer { chmod(folder.path, 0o755) }
        XCTAssertTrue(DirectoryWalker.isUnreadable(folder))
        XCTAssertFalse(PermissionService.canRead(folder))
    }

    func testHistoryReportUsesRealRecords() throws {
        let record = SessionRecord(
            id: UUID(), startedAt: Date(timeIntervalSince1970: 0), finishedAt: Date(timeIntervalSince1970: 8),
            mode: "manual", dryRun: false, modules: ["temp"], discoveredCount: 2, discoveredBytes: 20,
            deletedCount: 2, deletedBytes: 20, skippedCount: 1, errors: [], duration: 8
        )
        XCTAssertEqual(CleanRunResult(modules: [], record: record).completionTitle, "Cleaning complete")
        XCTAssertEqual(record.skippedCount, 1)
        let report = HistoryStore.report(from: [record])
        XCTAssertTrue(report.contains("Removed:"))
        XCTAssertTrue(report.contains("Files cleaned: 2"))
        XCTAssertFalse(report.contains("password"))
    }
}

final class MainInteractionTests: XCTestCase {
    @MainActor
    func testBrowserRowReviewsBothBrowsersAndLeavesTrashAlone() async throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        let trash = try fixture.write(relative: ".Trash/keep.txt")
        let model = MainViewModel(settings: SettingsViewModel(store: MemoryPreferenceStore(), loginItems: FakeLoginItems()),
            engine: CleaningEngine(locations: fixture.locations), history: HistoryStore(fileURL: fixture.root.appendingPathComponent("history.json")), closeApp: {})
        XCTAssertEqual(model.rows.map(\.id), ["junk", "browser"])
        await model.preview(browsersOnly: true)
        XCTAssertEqual(Set(model.estimates.map(\.id)), ["safari", "chrome"])
        model.cleanFromReview()
        for _ in 0..<100 where model.phase != .completed {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(model.phase, .completed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: trash.path))
        XCTAssertEqual(Set(model.result?.modules.map { $0.estimate.id } ?? []), ["safari", "chrome"])
    }

    @MainActor
    func testQuickCleanQuitsBrowsersAndPreservesSessions() async throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        let chrome = "Library/Application Support/Google/Chrome/Default"
        let safari = "Library/Containers/com.apple.Safari/Data/Library"
        let cacheFiles = try [fixture.write(relative: chrome + "/Cache/data_0"),
                              fixture.write(relative: safari + "/Caches/cache.db")]
        let sessionFiles = try [fixture.write(relative: chrome + "/Network/Cookies"),
                                fixture.write(relative: chrome + "/Login Data"),
                                fixture.write(relative: chrome + "/Local Storage/session"),
                                fixture.write(relative: safari + "/Cookies/Cookies.binarycookies"),
                                fixture.write(relative: safari + "/Caches/WebsiteData/IndexedDB/session")]
        let applications = RecordingBrowserApplications()
        let settings = SettingsViewModel(store: MemoryPreferenceStore(), loginItems: FakeLoginItems())
        settings.update { $0.reviewBeforeCleaning = false; $0.dryRun = false }
        let engine = CleaningEngine(locations: fixture.locations, applications: applications)
        let model = MainViewModel(settings: settings, engine: engine,
            history: HistoryStore(fileURL: fixture.root.appendingPathComponent("history.json")), closeApp: {})
        model.cleanNow()
        for _ in 0..<100 where model.phase != .completed {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(model.phase, .completed)
        let quit = await applications.quit
        XCTAssertEqual(quit, ["com.apple.Safari", "com.google.Chrome"])
        XCTAssertTrue(cacheFiles.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        XCTAssertTrue(sessionFiles.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    }

    @MainActor
    func testSettingsAndAccessGuideOpenTheSamePanelOnDifferentTabs() throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        let model = MainViewModel(settings: SettingsViewModel(store: MemoryPreferenceStore(), loginItems: FakeLoginItems()),
            engine: CleaningEngine(locations: fixture.locations), history: HistoryStore(fileURL: fixture.root.appendingPathComponent("history.json")),
            closeApp: {})
        model.openSettings()
        XCTAssertTrue(model.showSettings)
        XCTAssertEqual(model.settingsTab, .preferences)
        model.openAccessGuide()
        XCTAssertTrue(model.showSettings)
        XCTAssertEqual(model.settingsTab, .access)
    }

    @MainActor
    func testNormalLaunchAndLegacyInstallerArgumentOpenDashboardWithoutSetup() throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        let model = MainViewModel(settings: SettingsViewModel(store: MemoryPreferenceStore(), loginItems: FakeLoginItems()),
            engine: CleaningEngine(locations: fixture.locations), history: HistoryStore(fileURL: fixture.root.appendingPathComponent("history.json")),
            closeApp: {}, loginLaunchDetector: { false })
        for arguments in [[], ["--installation-complete"], []] {
            model.onAppear(arguments: arguments)
            XCTAssertFalse(model.showSettings)
            XCTAssertFalse(model.showDetails)
            XCTAssertEqual(model.phase, .idle)
        }
    }

    @MainActor
    func testTrashRequiresSeparateActionAndRecordsHistory() async throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        let file = try fixture.write(relative: ".Trash/.hidden", bytes: 17)
        let store = HistoryStore(fileURL: fixture.root.appendingPathComponent("history.json"))
        let model = MainViewModel(settings: SettingsViewModel(store: MemoryPreferenceStore(), loginItems: FakeLoginItems()),
            engine: CleaningEngine(locations: fixture.locations), history: store, closeApp: {})
        model.cleanNow()
        for _ in 0..<200 { if model.phase == .completed { break }; try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(model.phase, .completed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        model.cleanFromReview(selectedModuleIDs: ["trash"], emptyTrash: true)
        await Task.yield()
        for _ in 0..<200 { if !FileManager.default.fileExists(atPath: file.path) && model.phase == .completed { break }; try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(store.load().last?.deletedBytes, 17)
        XCTAssertFalse(model.showSettings)
    }

    @MainActor
    func testBlockedTrashDoesNotStopSystemJunkCleanup() async throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        let trash = try fixture.write(relative: ".Trash/keep", bytes: 12)
        let temp = try fixture.write(relative: "old.tmp", bytes: 10, age: -86_400 * 3, in: fixture.temporary)
        let model = MainViewModel(settings: SettingsViewModel(store: MemoryPreferenceStore(), loginItems: FakeLoginItems()),
            engine: CleaningEngine(locations: fixture.locations), history: HistoryStore(fileURL: fixture.root.appendingPathComponent("history.json")),
            closeApp: {})
        let trashRoot = trash.deletingLastPathComponent()
        chmod(trashRoot.path, 0)
        defer { chmod(trashRoot.path, 0o755) }
        model.cleanNow()
        for _ in 0..<200 { if model.phase == .completed { break }; try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(model.phase, .completed)
        chmod(trashRoot.path, 0o755)
        XCTAssertTrue(FileManager.default.fileExists(atPath: trash.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: temp.path))
        XCTAssertFalse(model.rows.first { $0.id == "junk" }?.needsAttention == true)
        XCTAssertFalse(model.rows.contains { $0.id == "health" || $0.id == "trash" })
    }
}

final class RelaunchTests: XCTestCase {
    func testRelaunchPreservesPathAsOneArgumentAndWaitsForExit() throws {
        let fixture = try Fixture()
        defer { fixture.destroy() }
        let marker = fixture.root.appendingPathComponent("opened")
        let opener = fixture.root.appendingPathComponent("open-fixture")
        try "#!/bin/sh\n/usr/bin/printf '%s\n' \"$@\" > \"\(marker.path)\"\n".write(to: opener, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: opener.path)
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["0.6"]
        try child.run()
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = RelaunchPlan(bundleURL: URL(fileURLWithPath: "/Applications/Clenzy $ Test.app"), pid: child.processIdentifier).arguments(opener: opener.path)
        try helper.run()
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        child.waitUntilExit()
        helper.waitUntilExit()
        XCTAssertEqual(helper.terminationStatus, 0)
        let opened = try String(contentsOf: marker, encoding: .utf8)
        XCTAssertEqual(opened, "-n\n/Applications/Clenzy $ Test.app\n--args\n--after-access-restart\n")
    }

    @MainActor
    func testPermissionQuitIsAcceptedImmediately() {
        XCTAssertEqual(AppLifecycleDelegate().applicationShouldTerminate(NSApplication.shared), .terminateNow)
    }
}


private actor RecordingBrowserApplications: ApplicationControlling {
    private(set) var quit: Set<String> = []

    func isRunning(bundleIdentifier: String) async -> Bool { !quit.contains(bundleIdentifier) }

    func requestQuit(bundleIdentifier: String) async -> Bool {
        quit.insert(bundleIdentifier)
        return true
    }
}
