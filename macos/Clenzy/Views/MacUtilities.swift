import AppKit
import SwiftUI
import Photos
import UserNotifications

struct CommandResult: Sendable {
    let status: Int32
    let text: String

    static func run(_ path: String, _ arguments: [String]) -> Self {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = arguments
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        task.standardInput = FileHandle.nullDevice
        do {
            try task.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            return Self(status: task.terminationStatus, text: String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        } catch { return Self(status: -1, text: error.localizedDescription) }
    }
}

struct MacUtilities: View {
    @EnvironmentObject private var settings: SettingsViewModel
    @State private var adwareReport = ""
    let tool: String
    let memory: MemorySnapshot
    var updatesChanged: ((Int?, Int?, Int?) -> Void)? = nil
    @State private var report = ""
    @AppStorage("monitor.daily") private var dailyScan = false
    @AppStorage("monitor.lowSpace") private var lowSpace = false
    @AppStorage("monitor.result") private var scheduledResult = ""
    @State private var busy = false
    @State private var hits: [KnownExecutableScan.Hit] = []
    @State private var quarantine: KnownExecutableScan.Hit?
    @State private var storeUpdates: [StoreUpdate] = []
    @State private var updates: [String] = []
    @State private var dropped: [ShredFile] = []
    @State private var confirming = false

    static let names = ["Photo bursts", "APFS snapshots", "Maintenance", "App updates", "Malware scan", "File shredder", "Performance"]
    private var brew: String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first(where: FileManager.default.isExecutableFile)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                switch tool {
                case "Photo bursts":
                    Button("Find bursts in Photos") {
                        busy = true
                        Task {
                            let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                            if status == .authorized || status == .limited {
                                report = await Task.detached(priority: .utility) {
                                    let options = PHFetchOptions()
                                    options.includeAllBurstAssets = true
                                    options.predicate = NSPredicate(format: "burstIdentifier != nil")
                                    let assets = PHAsset.fetchAssets(with: .image, options: options)
                                    var bursts: [String: (Date?, Int)] = [:]
                                    assets.enumerateObjects { asset, _, _ in
                                        guard let id = asset.burstIdentifier else { return }
                                        let previous = bursts[id]
                                        bursts[id] = (previous?.0 ?? asset.creationDate, (previous?.1 ?? 0) + 1)
                                    }
                                    let entries = bursts.values.sorted { ($0.0 ?? .distantPast) > ($1.0 ?? .distantPast) }
                                    return entries.isEmpty ? "No bursts in accessible photos." : entries.map { date, count in
                                        (date?.formatted() ?? "Unknown date") + " · " + String(count) + " photos"
                                    }.joined(separator: "\n")
                                }.value
                            } else { report = "Allow Photos access in System Settings to review bursts." }
                            busy = false
                        }
                    }
                case "APFS snapshots":
                    Button("List startup snapshots") { run("/usr/sbin/diskutil", ["apfs", "listSnapshots", "/"]) }
                    Button("List data snapshots") { run("/usr/sbin/diskutil", ["apfs", "listSnapshots", "/System/Volumes/Data"]) }
                case "Maintenance":
                    Text("Check the startup volume or rebuild your account’s Quick Look thumbnail cache.")
                    HStack {
                        Button("Verify startup volume") { run("/usr/sbin/diskutil", ["verifyVolume", "/"]) }
                        Button("Flush DNS…") { run("/usr/bin/osascript", ["-e", #"do shell script "/usr/bin/dscacheutil -flushcache && /usr/bin/killall -HUP mDNSResponder" with administrator privileges"#]) }
                        Button("Reindex Spotlight…") { run("/usr/bin/osascript", ["-e", #"do shell script "/usr/bin/mdutil -E /" with administrator privileges"#]) }
                        Button("Reset thumbnails") { run("/usr/bin/qlmanage", ["-r", "cache"]) }
                    }
                case "Performance":
                    Toggle("Daily cleanup scan while Clenzy is open", isOn: $dailyScan)
                    Toggle("Notify below 10 GB available", isOn: $lowSpace)
                        .onChange(of: lowSpace) { enabled in
                            if enabled { UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in } }
                        }
                    if dailyScan && !scheduledResult.isEmpty { Text(scheduledResult).font(.caption) }
                    HealthHistory(memory: memory)
                    Button("Network traffic by interface") { run("/usr/sbin/netstat", ["-ibn"]) }
                    Button("Connected device batteries") { run("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-detailLevel", "mini"]) }
                    Button("Sample CPU and processes") { run("/usr/bin/top", ["-l", "2", "-s", "1", "-n", "10", "-o", "cpu", "-stats", "pid,command,cpu,mem"]) }
                case "App updates":
                    Text("Check installed Homebrew casks for available updates. Check Apple and vendor feeds to look up App Store and supported directly installed apps.")
                    HStack {
                        Button("Check cask updates") {
                            guard let brew else { report = "Homebrew is unavailable on this Mac."; return }
                            updates = []
                            run(brew, ["outdated", "--cask", "--quiet"]) { result in
                                if result.status == 0 {
                                    updates = result.text.split(separator: "\n").map(String.init).filter(Self.isCask)
                                    updatesChanged?(nil, updates.count, nil)
                                    report = updates.isEmpty ? "No outdated casks reported." : "Choose an app to upgrade."
                                }
                            }
                        }
                        Button("Check Apple and vendor feeds") {
                            checkStoreUpdates()
                        }
                    }
                    ForEach(storeUpdates) { app in
                        HStack {
                            Text(app.name)
                            Text(app.current + " → " + app.latest).foregroundStyle(OpsTheme.mint)
                            Spacer()
                            if app.store.isFileURL { Button("Open app to update") { NSWorkspace.shared.open(app.store) } } else { Link("Update in App Store", destination: app.store) }
                        }
                    }
                    ForEach(updates, id: \.self) { name in
                        HStack {
                            Text(name)
                            Spacer()
                            Button("Upgrade") {
                                if let brew {
                                    run(brew, ["upgrade", "--cask", name]) { result in
                                        if result.status == 0 { updates.removeAll { $0 == name }; updatesChanged?(nil, updates.count, nil) }
                                    }
                                }
                            }
                        }
                    }
                case "Malware scan":
                    Text("Check executables against the standalone file identities in Apple’s local XProtect database. This scan covers a subset of XProtect signatures.")
                    HStack {
                        Button("Scan Downloads") { malwareScan(full: false) }
                        Button("Scan apps and Downloads") { malwareScan(full: true) }
                        if let scanner = ["/opt/homebrew/bin/clamscan", "/usr/local/bin/clamscan"].first(where: FileManager.default.isExecutableFile) {
                            Button("Full signature scan") {
                                hits = []
                                quarantine = nil
                                run(scanner, ["--recursive", "--infected", "/Applications", FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads").path])
                            }
                        }
                        Button("XProtect status") { run("/usr/bin/xprotect", ["status"]) }
                    }
                    if !adwareReport.isEmpty { Text(adwareReport).font(.caption).textSelection(.enabled) }
                    ForEach(hits) { hit in
                        HStack {
                            Text(hit.name + " · " + hit.url.path)
                            Spacer()
                            Button("Review removal") { quarantine = hit }
                        }
                    }
                    if let hit = quarantine {
                        HStack {
                            Text("Move the matching executable to Trash?")
                            Button("Cancel") { quarantine = nil }
                            Button("Move to Trash", role: .destructive) {
                                quarantine = nil
                                do {
                                    guard KnownExecutableScan.digest(hit.url) == hit.digest else { report = "File changed. Scan again."; return }
                                    try RemovalHistory.shared.move(hit.url, batch: RemovalBatch(title: "Malware scan"))
                                    hits.removeAll { $0.id == hit.id }
                                    report = "Moved to Trash."
                                } catch { report = error.localizedDescription }
                            }
                        }
                    }
                default:
                    Text("Drop files here to overwrite their contents once and permanently delete them. Backups, snapshots and SSD copies may still exist.")
                    ShredChooser(selection: $dropped, exclusions: settings.preferences.excludedPaths).disabled(confirming)
                    ForEach(dropped) { file in
                        HStack { Text(file.url.path).lineLimit(2); Spacer(); Button("Remove") { dropped.removeAll { $0.id == file.id } } }
                    }
                    if confirming {
                        Text("Permanently delete the listed files? This bypasses Trash.")
                        HStack {
                            Button("Cancel") { confirming = false }
                            Button("Permanently delete", role: .destructive) { deleteDropped() }
                        }
                    } else {
                        Button("Review deletion") { confirming = true }.disabled(dropped.isEmpty)
                    }
                }
                if busy { ProgressView().controlSize(.small) }
                if !report.isEmpty { Text(report).font(.system(.caption, design: .monospaced)).textSelection(.enabled) }
            }.frame(maxWidth: .infinity, alignment: .leading).modifier(GlassCard()).disabled(busy)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if tool == "App updates", !busy { checkStoreUpdates() }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard tool == "File shredder", !busy, !confirming else { return false }
            for url in urls where !dropped.contains(where: { $0.url == url }) {
                if let file = ShredFile(url) { dropped.append(file) }
                else { report = "Only regular files with one local path can be shredded." }
            }
            return true
        }
    }

    private func checkStoreUpdates() {
        guard !busy else { return }
        busy = true
        Task {
            let result = await StoreUpdate.check()
            storeUpdates = result.items
            updatesChanged?(result.items.count, nil, result.failed)
            report = String(result.checked) + " checked · " + String(result.items.count) + " updates · " + String(result.failed) + " unavailable."
            busy = false
        }
    }

    static func isCask(_ value: String) -> Bool {
        value.range(of: #"^[a-z0-9][a-z0-9+@._-]*$"#, options: .regularExpression) != nil
    }

    private func deleteDropped() {
        let files = dropped
        busy = true
        confirming = false
        Task {
            let remaining = await Task.detached(priority: .utility) { files.filter { !$0.erase() } }.value
            report = String(files.count - remaining.count) + " shredded · " + String(remaining.count) + " skipped or failed."
            dropped = remaining
            busy = false
        }
    }

    private func malwareScan(full: Bool) {
        guard !busy else { return }
        busy = true
        hits = []
        quarantine = nil
        report = ""
        var roots = [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")]
        if full { roots.append(URL(fileURLWithPath: "/Applications")) }
        let scope = roots
        let exclusions = settings.preferences.excludedPaths
        adwareReport = ""
        Task {
            defer { busy = false }
            let indicators = await Task.detached(priority: .utility) { AdwareReview.scan(home: FileManager.default.homeDirectoryForCurrentUser, exclusions: exclusions) }.value
            adwareReport = indicators.isEmpty ? "No matching adware names in accessible startup items and browser extensions." : "Names to review (a name alone does not establish infection):\n" + indicators.joined(separator: "\n")
            do {
                let result = try await Task.detached(priority: .utility) {
                    let path = "/Library/Apple/System/Library/CoreServices/XProtect.bundle/Contents/Resources/XProtect.plist"
                    let rules = try KnownExecutableScan.identities(Data(contentsOf: URL(fileURLWithPath: path)))
                    guard !rules.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                    return KnownExecutableScan.run(roots: scope, rules: rules)
                }.value
                hits = result.hits
                report = String(result.checked) + " executables checked · " + String(hits.count) + " exact matches · " + String(result.skipped) + " skipped."
            } catch { report = "XProtect file identities unavailable. " + error.localizedDescription }
        }
    }

    private func run(_ path: String, _ args: [String], completion: ((CommandResult) -> Void)? = nil) {
        guard !busy else { return }
        busy = true
        report = ""
        Task {
            let result = await Task.detached(priority: .utility) { CommandResult.run(path, args) }.value
            report = result.text.isEmpty ? "Exit status \(result.status)" : result.text
            completion?(result)
            busy = false
        }
    }
}
