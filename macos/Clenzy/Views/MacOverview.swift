import ImageIO
import SwiftUI
import AppKit

struct MacOverview: View {
    @ObservedObject var model: MainViewModel
    let close: () -> Void
    @State private var showAdvanced = false
    @State private var showToolSearch = false
    @State private var toolSearch = ""
    @State private var fileSearch = ""
    @FocusState private var toolSearchFocused: Bool
    @State private var selectedTool: String?
    @State private var findings: [StorageFinding] = []
    @State private var scanning = false
    @State private var scanID = UUID()
    @State private var scanMessage = ""
    @State private var selectedFiles = Set<String>()
    @State private var confirmTrash = false

    @State private var showRestoreHistory = false
    @State private var expandedApps = Set<String>()
    @State private var trashMessage = ""
    @State private var securityResults: [(String, String)] = []

    @State private var summaries = UserDefaults.standard.dictionary(forKey: "overview.summaries") as? [String: String] ?? [:]
    @State private var checked = UserDefaults.standard.dictionary(forKey: "overview.checked") as? [String:Date] ?? [:]
    @State private var checkingUpdates = false
    @State private var bars = UserDefaults.standard.dictionary(forKey: "overview.bars") as? [String: [Double]] ?? [:]
    @State private var readyBytes = (UserDefaults.standard.object(forKey: "overview.cleanupReadyBytes") as? NSNumber)?.int64Value
    @State private var measuredAt = UserDefaults.standard.object(forKey: "overview.cleanupReadyDate") as? Date
    @State private var blockedCleanup = UserDefaults.standard.integer(forKey: "overview.cleanupBlocked")
    @State private var showingPlan = false
    @State private var planAvailable = false
    @State private var planError = ""
    @State private var reviewing = false
    @State private var orderByLastUse = false
    @State private var mapFolder: URL?
    @State private var pendingEviction: URL?
    @EnvironmentObject private var settings: SettingsViewModel

    private static func checkAge(since date: Date, now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
        if minutes < 1 { return "Just now" }
        if minutes < 60 { return "\(minutes) min ago" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours) hr ago" }
        let days = hours / 24
        return days == 1 ? "1 day ago" : "\(days) days ago"
    }

    @AppStorage("strictPhotoMatching") private var strictPhotos = false

    private let declutter: [(String, String, String)] = [
        ("Large files", "doc.text.magnifyingglass", "Review large and old files"),
        ("Duplicates", "square.on.square", "Compare identical files"),
        ("Similar photos", "photo.on.rectangle", "Review related photos"),
        ("Photo bursts", "rectangle.stack", "Review bursts in Photos"),
        ("Photos & videos", "photo.stack", "Browse media by size or last use"),
        ("App leftovers", "archivebox", "Review possible support folders"),
        ("App uninstaller", "app.badge", "Review apps and their files"),
        ("Cloud storage", "icloud", "Review downloaded cloud files"),
    ]

    private let utilities: [(String, String, String)] = [
        ("Maintenance", "wrench.and.screwdriver", "Mac troubleshooting tools"),
        ("App updates", "arrow.down.circle", "Find available updates"),
        ("Extensions", "puzzlepiece.extension", "Review installed add-ons"),
        ("Security", "shield", "Check macOS protections"),
        ("Malware scan", "ladybug", "Review potential threats"),
        ("Privacy", "hand.raised", "Review browser and recent data"),
        ("Performance", "cpu", "Sample CPU and process activity"),
        ("Startup items", "power", "Review launch agents and daemons"),
        ("File shredder", "scissors", "Permanently delete chosen files")
    ]

    private let storage = [
        ("System data", "externaldrive", "Understand Library storage"),
        ("Storage map", "folder", "Explore folders by size"),
        ("Developer storage", "hammer", "Local models and workspaces"),
        ("APFS snapshots", "clock.arrow.circlepath", "Startup disk snapshots")
    ]
    private var tools: [(String, String, String)] { storage + declutter + utilities }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(isGroupedReview ? (selectedTool ?? "Advanced tools") : showAdvanced ? "Advanced tools" : "Your Mac overview")
                        .font(.system(size: 27, weight: .semibold, design: .rounded))
                    if showAdvanced && !isGroupedReview {
                        Text(showAdvanced ? "Storage, maintenance and protection tools." : "Storage, cleanup and system activity.")
                            .foregroundStyle(OpsTheme.secondary)
                    }
                }
                Spacer()
                if showAdvanced {
                    Button("Overview") { selectedTool = nil; showAdvanced = false }
                } else {
                    Button("Advanced tools") { showingPlan = false; showAdvanced = true }
                }
                Button {
                    showToolSearch.toggle()
                    toolSearchFocused = showToolSearch
                } label: { Label("Find a tool", systemImage: "magnifyingglass") }
                    .keyboardShortcut("k", modifiers: .command)
                Button("Home") { close() }.keyboardShortcut(.cancelAction)
            }
            if showToolSearch {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Find a tool", text: $toolSearch).focused($toolSearchFocused)
                    let matches = tools.filter { toolSearch.isEmpty || $0.0.localizedCaseInsensitiveContains(toolSearch) }
                    if matches.isEmpty { Text("No matching tools").foregroundStyle(OpsTheme.secondary) }
                    ForEach(Array(matches.prefix(6)), id: \.0) { tool in
                        Button {
                            showToolSearch = false
                            showAdvanced = true
                            selectedTool = tool.0
                            mapFolder = nil
                            scan(tool.0)
                        } label: { Label(tool.0, systemImage: tool.1) }
                    }
                }.modifier(GlassCard())
            }
            if showingPlan {
                ScanDetailsView(model: model, overviewPlan: true, optionalFindings: summaries,
                                leave: { showingPlan = false }, startCleanup: close, openFinding: { name in
                    showingPlan = false
                    showAdvanced = true
                    selectedTool = name
                    scan(name)
                })
            } else if let selectedTool {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Button("← Advanced tools") { self.selectedTool = nil; mapFolder = nil; pendingEviction = nil; confirmTrash = false }
                        if ["App uninstaller", "Large files", "Photos & videos"].contains(selectedTool) {
                            Toggle("Oldest use first", isOn: $orderByLastUse).toggleStyle(.checkbox)
                            TextField("Filter by name, type or folder", text: $fileSearch)
                                .textFieldStyle(.roundedBorder).frame(maxWidth: 245)
                        }
                        if selectedTool == "Similar photos" {
                            Toggle("Strict matches", isOn: $strictPhotos).toggleStyle(.checkbox)
                                .onChange(of: strictPhotos) { _ in scan("Similar photos") }
                        }
                        if selectedTool == "Storage map", let folder = mapFolder {
                            Button("Home folders") { mapFolder = nil; scan("Storage map") }
                            Button("Back") { let parent = folder.deletingLastPathComponent(); mapFolder = parent == FileManager.default.homeDirectoryForCurrentUser ? nil : parent; scan("Storage map") }
                            Text(folder.lastPathComponent).font(.caption)
                        }
                        Spacer()
                        if !MacUtilities.names.contains(selectedTool) { Button(scanning ? "Scanning…" : "Scan again") { scan(selectedTool) }.disabled(scanning) }
                    }
                    if isGroupedReview {
                        similarPhotoSummary
                    } else {
                    HStack(spacing: 14) {
                        Image(systemName: tools.first(where: { $0.0 == selectedTool })?.1 ?? "folder")
                            .font(.title2).foregroundStyle(toolColor(selectedTool))
                            .frame(width: 46, height: 46)
                            .background(toolColor(selectedTool).opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(selectedTool).font(.title2.bold())
                            Text(scanMessage).font(.caption).foregroundStyle(OpsTheme.secondary)
                        }
                        Spacer()
                        if !findings.isEmpty {
                            Text("\(findings.count) items").font(.caption.monospaced()).foregroundStyle(OpsTheme.mint)
                        }
                    }.modifier(GlassCard())
                    }
                    if selectedTool == "Privacy" { PrivacyControls(exclusions: settings.preferences.excludedPaths) { scan("Privacy") } }
                    if selectedTool == "Security" {
                        ForEach(securityResults, id: \.0) { result in
                            HStack {
                                Image(systemName: "shield").foregroundStyle(OpsTheme.mint)
                                Text(result.0).fontWeight(.semibold)
                                Spacer()
                                Text(result.1).foregroundStyle(OpsTheme.secondary)
                            }.modifier(GlassCard())
                        }
                    }
                    if MacUtilities.names.contains(selectedTool) { MacUtilities(tool: selectedTool, memory: model.memory, updatesChanged: { store, casks, failed in
                        let old = (summaries["App updates"] ?? "").components(separatedBy: " · ")
                        let apple = store.map { "\($0) Apple/vendor updates" } ?? old.first ?? "Not checked"
                        let brew = casks.map { "\($0) Homebrew" } ?? (old.count > 1 ? old[1] : "Homebrew not checked")
                        let unavailable = failed.map { "\($0) lookups unavailable" } ?? (old.count > 2 ? old[2] : "")
                        summaries["App updates"] = [apple, brew, unavailable].filter { !$0.isEmpty }.joined(separator: " · ")
                        remember("App updates")
                    }).id(selectedTool) } else {
                    if selectedTool == "Storage map" || selectedTool == "System data" {
                        storageBlocks
                    }
                    if isGroupedReview {
                        similarPhotoResults
                    } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(visibleFindings) { finding in
                                HStack(spacing: 14) {
                                    if ["Large files", "Photos & videos", "Duplicates", "App uninstaller", "Privacy"].contains(selectedTool) {
                                        Toggle("Select \(finding.url.lastPathComponent)", isOn: Binding(
                                            get: { selectedFiles.contains(finding.id) },
                                            set: { selected in
                                                if selected { selectedFiles.insert(finding.id) } else { selectedFiles.remove(finding.id) }
                                            }
                                        )).labelsHidden().toggleStyle(.checkbox)
                                    }
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: finding.url.path))
                                        .resizable().frame(width: 30, height: 30)
                                    VStack(alignment: .leading, spacing: 4) {
                                        if let group = finding.group { Text(group).font(.caption2.monospaced()).foregroundStyle(OpsTheme.mint) }
                                        Text(finding.url.lastPathComponent).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                        HStack(spacing: 6) {
                                            Text(finding.url.deletingLastPathComponent().path).lineLimit(1).truncationMode(.middle)
                                            Text("·")
                                            Text(finding.lastOpenedText).fixedSize()
                                        }.font(.caption).foregroundStyle(OpsTheme.secondary)
                                    }
                                    Spacer()
                                    Text(ByteFormat.string(from: finding.bytes)).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(toolColor(selectedTool))
                                    if selectedTool == "App uninstaller", finding.owner == nil,
                                       let identifier = Bundle(url: finding.url)?.bundleIdentifier,
                                       findings.contains(where: { $0.owner == identifier }) {
                                        Button("Review reset") {
                                            selectedFiles = Set(findings.filter { $0.owner == identifier }.map(\.id))
                                            expandedApps.insert(finding.id)
                                            trashMessage = "App data selected for reset. Review before moving to Trash."
                                        }
                                        Button(expandedApps.contains(finding.id) ? "Hide app data" : "Review app data") {
                                            if !expandedApps.insert(finding.id).inserted { expandedApps.remove(finding.id) }
                                        }
                                    }
                                    if selectedTool == "Storage map", finding.isFolder {
                                        Button("Explore") { mapFolder = finding.url; scan("Storage map") }
                                    }
                                    if selectedTool == "Cloud storage", finding.canEvict {
                                        Button("Free local copy") { pendingEviction = finding.url }
                                    }
                                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([finding.url]) }.buttonStyle(.bordered).tint(OpsTheme.mint)
                                }.modifier(GlassCard())
                            }
                        }.padding(.vertical, 2)
                    }
                    }
                    if ["Large files", "Photos & videos", "Duplicates", "Similar photos", "App uninstaller", "Privacy"].contains(selectedTool) {
                        HStack {
                            Text(trashMessage.isEmpty ? selectionSummary : trashMessage)
                                .font(.caption).foregroundStyle(OpsTheme.secondary)
                            Spacer()
                            Button("Recently removed") { showRestoreHistory.toggle() }
                            Button("Move selected to Trash") { confirmTrash = true }
                                .disabled(selectedFiles.isEmpty || scanning)
                        }
                    }
                }
                if showRestoreHistory { RecentlyRemovedView() }
                if let url = pendingEviction {
                    HStack {
                        Text("Remove the local download of " + url.lastPathComponent + "? The cloud provider manages the online copy.")
                        Spacer()
                        Button("Cancel") { pendingEviction = nil }
                        Button("Remove download") {
                            pendingEviction = nil
                            do {
                                let providerRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/CloudStorage").path + "/OneDrive"
                                if url.path.hasPrefix(providerRoot), url.resolvingSymlinksInPath().path == url.path,
                                   (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                                    guard !NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == "com.microsoft.OneDrive" }) else { scanMessage = "Quit OneDrive before changing its Files On-Demand state."; return }
                                    Task {
                                        let result = await Task.detached { CommandResult.run(StorageFinding.oneDriveCLI, ["/unpin", url.path]) }.value
                                        scanMessage = result.status == 0 ? "OneDrive accepted the online-only request." : result.text
                                        if result.status == 0 { findings.removeAll { $0.url == url } }
                                    }
                                    return
                                }
                                guard StorageFinding.evictable(url) else { scanMessage = "The file is still syncing or unavailable."; return }
                                try FileManager.default.evictUbiquitousItem(at: url)
                                findings.removeAll { $0.url == url }
                                scanMessage = "Local download removed."
                            } catch { scanMessage = error.localizedDescription }
                        }
                    }.modifier(GlassCard())
                }
                if confirmTrash {
                    HStack {
                        Text("Move the selected items to Trash?")
                        Spacer()
                        Button("Cancel") { confirmTrash = false }
                        Button("Move to Trash", role: .destructive) { confirmTrash = false; moveSelectedToTrash() }
                    }.modifier(GlassCard())
                }
                }
            } else if showAdvanced {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], spacing: 12) {
                        ForEach(tools, id: \.0) { tool in
                            Button {
                                selectedTool = tool.0
                                scan(tool.0)
                            } label: {
                            VStack(alignment: .leading, spacing: 9) {
                                Image(systemName: tool.1).foregroundStyle(toolColor(tool.0))
                                Text(tool.0).font(.headline)
                                Text(tool.2).font(.caption).foregroundStyle(OpsTheme.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 95, alignment: .leading)
                            .modifier(GlassCard())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack {
                            VStack(alignment: .leading, spacing: 8) {
                                Label("Cleanup", systemImage: "sparkles").font(.headline).foregroundStyle(OpsTheme.mint)
                                Text(readyBytes.map { $0 == 0 && blockedCleanup > 0 ? "Partial scan" : ByteFormat.string(from: $0) + " eligible" } ?? "Ready to scan")
                                    .font(.system(size: 28, weight: .bold, design: .rounded))
                                HStack {
                                    Button(reviewing ? "Scanning…" : "Scan Mac") { reviewMac() }
                                        .buttonStyle(.borderedProminent).tint(OpsTheme.mintDeep).disabled(reviewing)
                                        .help("Includes Apple, vendor and Homebrew update checks")
                                    if planAvailable { Button("View plan") { showingPlan = true } }
                                    if blockedCleanup > 0 { Text("\(blockedCleanup) skipped").font(.caption).foregroundStyle(OpsTheme.amber) }
                                }
                                if !planError.isEmpty { Text(planError).font(.caption) }
                            }
                            Spacer()
                            if let disk = model.health.disk {
                                VStack(alignment: .trailing, spacing: 8) {
                                    Text(disk.volumeName).font(.caption.bold()).foregroundStyle(OpsTheme.sky)
                                    Text(ByteCountFormatter.string(fromByteCount: disk.availableBytes, countStyle: .decimal) + " available").font(.title3.bold())
                                    DisclosureGroup("Disk details") {
                                        Text(ByteCountFormatter.string(fromByteCount: disk.totalBytes, countStyle: .decimal) + " capacity")
                                        if let free = disk.immediatelyFreeBytes {
                                            Text(ByteCountFormatter.string(fromByteCount: free, countStyle: .decimal) + " free now")
                                            Text(ByteCountFormatter.string(fromByteCount: max(0, disk.availableBytes - free), countStyle: .decimal) + " additionally available")
                                        }
                                    }.font(.caption).frame(width: 210, alignment: .trailing)
                                    GeometryReader { bar in
                                        let total = Double(max(1, disk.totalBytes))
                                        let used = max(0, min(disk.totalBytes, disk.usedBytes))
                                        let reclaim = min(used, max(0, readyBytes ?? 0))
                                        HStack(spacing: 0) {
                                            OpsTheme.sky.frame(width: bar.size.width * Double(used - reclaim) / total)
                                            OpsTheme.sage.frame(width: bar.size.width * Double(reclaim) / total)
                                            OpsTheme.cardStroke
                                        }.clipShape(Capsule())
                                    }.frame(width: 210, height: 7)
                                }
                            }
                        }.modifier(GlassCard())
                        OverviewVitals(model: model)
                        overviewSection("Security & updates", items: utilities.filter { ["Security","App updates"].contains($0.0) })
                        overviewSection("Storage", items: storage)
                        overviewSection("Declutter", items: declutter)
                        overviewSection("Maintenance & protection", items: utilities.filter { !["Security","App updates"].contains($0.0) })
                    }
                }

            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(ClenzyBackground())
        .foregroundStyle(OpsTheme.text)
        .tint(OpsTheme.mint)
        .onAppear {

            if measuredAt == nil && !reviewing { reviewMac(headlineOnly: true) }
        }
    }
    private var visibleFindings: [StorageFinding] {
        let rows = orderedFindings
        guard selectedTool == "App uninstaller" else {
            return rows.filter { fileSearch.isEmpty || $0.id.localizedCaseInsensitiveContains(fileSearch) || $0.group?.localizedCaseInsensitiveContains(fileSearch) == true }
        }
        let children = Dictionary(grouping: rows.filter { $0.owner != nil }, by: { $0.owner! })
        return rows.filter { $0.owner == nil }.flatMap { app -> [StorageFinding] in
            let support = Bundle(url: app.url)?.bundleIdentifier.flatMap { children[$0] } ?? []
            let matches = fileSearch.isEmpty || app.id.localizedCaseInsensitiveContains(fileSearch)
            if matches { return [app] + (expandedApps.contains(app.id) ? support : []) }
            let hits = support.filter { $0.id.localizedCaseInsensitiveContains(fileSearch) }
            return hits.isEmpty ? [] : [app] + hits
        }
    }

    private var orderedFindings: [StorageFinding] {
        guard orderByLastUse, ["App uninstaller", "Large files", "Photos & videos"].contains(selectedTool) else { return findings }
        return findings.sorted {
            let left = $0.lastOpened ?? .distantFuture
            let right = $1.lastOpened ?? .distantFuture
            return left == right ? $0.id < $1.id : left < right
        }
    }

    private func checkUpdates() async {
        guard !checkingUpdates else { return }
        checkingUpdates = true
        defer { checkingUpdates = false }
        let store = await StoreUpdate.check()
        let brew = await Task.detached {
            ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first(where: FileManager.default.isExecutableFile)
                .map { CommandResult.run($0, ["outdated", "--cask", "--quiet"]) }
        }.value
        let casks = brew?.status == 0 ? brew?.text.split(separator: "\n").map(String.init).filter(MacUtilities.isCask).count : nil
        summaries["App updates"] = String(store.items.count) + " Apple/vendor updates · " + (casks.map(String.init) ?? "unavailable") + " Homebrew · " + String(store.failed) + " lookups unavailable"
        remember("App updates")
    }

    private func remember(_ tool: String) {
        checked[tool] = Date()
        UserDefaults.standard.set(checked, forKey: "overview.checked")
        UserDefaults.standard.set(summaries, forKey: "overview.summaries")
    }

    private func reviewMac(headlineOnly: Bool = false) {
        guard !reviewing else { return }
        reviewing = true
        let exclusions = settings.preferences.excludedPaths
        Task {
            let cleanup = try? await model.overviewCleanup(fullPlan: !headlineOnly)
            if !headlineOnly { planAvailable = cleanup != nil; planError = cleanup == nil ? "Cleanup measurement unavailable. Try scanning again." : "" }
            readyBytes = cleanup?.bytes
            blockedCleanup = cleanup?.blocked ?? 0
            UserDefaults.standard.set(blockedCleanup, forKey: "overview.cleanupBlocked")
            measuredAt = readyBytes == nil ? nil : Date()
            UserDefaults.standard.set(readyBytes, forKey: "overview.cleanupReadyBytes")
            UserDefaults.standard.set(measuredAt, forKey: "overview.cleanupReadyDate")
            let protection = await Task.detached(priority: .utility) {
                [("/usr/bin/fdesetup", ["status"]), ("/usr/bin/csrutil", ["status"]), ("/usr/sbin/spctl", ["--status"]), ("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"])].map { CommandResult.run($0.0, $0.1) }
            }.value
            let attention = protection.filter { $0.status == 0 && ($0.text.localizedCaseInsensitiveContains("disabled") || $0.text.contains("FileVault is Off")) }.count
            summaries["Security"] = String(attention) + " to review · " + String(protection.filter { $0.status != 0 }.count) + " unavailable"
            remember("Security")
            if headlineOnly { reviewing = false; return }
            async let updateCheck: Void = checkUpdates()
            for name in ["App uninstaller", "Storage map", "System data", "Startup items", "Extensions", "Large files", "Duplicates", "Similar photos", "Cloud storage", "Privacy"] {
                let strict = strictPhotos
                let result = await Task.detached(priority: .utility) { StorageFinding.scan(name, strictPhotos: strict, exclusions: exclusions) }.value
                bars[name] = OverviewMetrics.segments(name, result.items)
                UserDefaults.standard.set(bars, forKey: "overview.bars")
                summaries[name] = await Task.detached { name == "Startup items" ? OverviewMetrics.startup(result.items) : OverviewMetrics.summary(name, result.items) }.value
                remember(name)
            }
            await updateCheck
            if planAvailable && selectedTool == nil && !showAdvanced { showingPlan = true }
            UserDefaults.standard.set(summaries, forKey: "overview.summaries")
            reviewing = false
        }
    }

    private func overviewSection(_ title: String, items: [(String, String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: min(4, items.count)), spacing: 12) {
                ForEach(items, id: \.0) { item in
                    Button {
                        showAdvanced = true
                        selectedTool = item.0
                        scan(item.0)
                    } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 8) {
                                Image(systemName: item.1).foregroundStyle(toolColor(item.0))
                                Text(item.0).font(.headline).lineLimit(1)
                            }
                            if let values = bars[item.0], !values.isEmpty {
                                GeometryReader { bounds in
                                    HStack(spacing: 0) {
                                        ForEach(values.indices, id: \.self) { i in
                                            [OpsTheme.sage, OpsTheme.sky, OpsTheme.lilac, OpsTheme.sand][i % 4].frame(width: bounds.size.width * values[i])
                                        }
                                    }.clipShape(Capsule())
                                }.frame(height: 5)
                            }
                            Text(cardSummary(item.0, fallback: item.2)).font(.callout).lineLimit(1).foregroundStyle(OpsTheme.secondary)
                            Spacer(minLength: 0)
                            if let date = checked[item.0] {
                                TimelineView(.periodic(from: date, by: 60)) { context in
                                    Text("Last checked · " + Self.checkAge(since: date, now: context.date))
                                        .font(.caption2)
                                        .foregroundStyle(OpsTheme.secondary)
                                }
                                .help(date.formatted())
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, minHeight: 100, maxHeight: 100, alignment: .topLeading)
                        .background(OpsTheme.overviewSurface, in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(toolColor(item.0).opacity(0.32)))
                        .help(summaries[item.0] ?? item.2)
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private var storageBlocks: some View {
        let largest = Array(findings.filter { $0.bytes > 0 }.prefix(8))
        let total = findings.reduce(0.0) { $0 + Double($1.bytes) }
        let shown = largest.reduce(0.0) { $0 + Double($1.bytes) }
        return GeometryReader { layout in
            if total > 0 {
                HStack(spacing: 0) {
                    ForEach(Array(largest.enumerated()), id: \.element.id) { index, item in
                        let width = layout.size.width * Double(item.bytes) / total
                        Button {
                            if item.isFolder { selectedTool = "Storage map"; mapFolder = item.url; scan("Storage map") }
                            else { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                        } label: {
                            ZStack {
                                [OpsTheme.sage, OpsTheme.sky, OpsTheme.lilac, OpsTheme.sand][index % 4]
                                if width >= 72 {
                                    VStack(spacing: 4) {
                                        Text(item.url.lastPathComponent).font(.caption.bold()).lineLimit(1)
                                        Text(ByteFormat.string(from: item.bytes)).font(.caption2)
                                    }.padding(4).foregroundStyle(.black)
                                }
                            }.frame(width: width)
                        }.buttonStyle(.plain)
                            .accessibilityLabel(item.url.lastPathComponent + " · " + ByteFormat.string(from: item.bytes))
                            .help(item.url.path + " · " + ByteFormat.string(from: item.bytes))
                    }
                    if shown < total {
                        OpsTheme.cardStroke.help("Remaining measured items")
                    }
                }.clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }.frame(height: total > 0 ? 72 : 0)
    }

    private var isGroupedReview: Bool { selectedTool == "Similar photos" || selectedTool == "Duplicates" }

    private var photoGroups: [[StorageFinding]] {
        PhotoSimilarity.reviewGroups(findings)
    }

    private var selectionSummary: String {
        let count = "\(selectedFiles.count) selected"
        guard isGroupedReview, !selectedFiles.isEmpty else { return count }
        let bytes = findings.filter { selectedFiles.contains($0.id) }.reduce(Int64(0)) { $0 + $1.bytes }
        return count + " · " + ByteFormat.string(from: bytes)
    }

    private var similarPhotoSummary: some View {
        HStack(spacing: 16) {
            Image(systemName: selectedTool == "Duplicates" ? "square.on.square" : "photo.on.rectangle")
                .font(.title2).foregroundStyle(OpsTheme.lilac)
            VStack(alignment: .leading, spacing: 4) {
                Text(scanning ? "Finding matches…" : photoGroups.isEmpty ? "No matching groups to review" : "\(photoGroups.count) groups to review")
                    .font(.headline)
                Text(photoGroups.isEmpty ? scanMessage : "Click items to change the selection. Keep at least one per group.")
                    .font(.caption).foregroundStyle(OpsTheme.secondary)
            }
            Spacer()
            Button("Clear selection") {
                selectedFiles.removeAll()
                trashMessage = ""
            }.disabled(selectedFiles.isEmpty)
            Button("Select all extras") {
                selectedFiles = Set(photoGroups.flatMap { $0.dropFirst().map(\.id) })
                trashMessage = ""
            }.buttonStyle(.borderedProminent).tint(OpsTheme.mintDeep)
                .disabled(scanning || photoGroups.isEmpty)
        }.modifier(GlassCard())
    }

    private var similarPhotoResults: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                ForEach(Array(photoGroups.enumerated()), id: \.offset) { _, group in
                    photoGroup(group)
                }
            }.padding(.vertical, 2)
        }
    }

    private func photoGroup(_ group: [StorageFinding]) -> some View {
        let selected = group.filter { selectedFiles.contains($0.id) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(group.count) " + (selectedTool == "Duplicates" ? "identical files" : "similar photos")).font(.headline)
                Spacer()
                if !selected.isEmpty {
                    Text("\(selected.count) selected · " + ByteFormat.string(from: selected.reduce(Int64(0)) { $0 + $1.bytes }))
                        .font(.caption).foregroundStyle(OpsTheme.lilac)
                }
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(group) { photo in
                        let isSelected = selectedFiles.contains(photo.id)
                        let lastKept = !isSelected && selected.count == group.count - 1
                        VStack(alignment: .leading, spacing: 5) {
                            Button {
                                if isSelected { selectedFiles.remove(photo.id) } else { selectedFiles.insert(photo.id) }
                                trashMessage = ""
                            } label: {
                                Group {
                                    if selectedTool == "Duplicates" {
                                        Image(nsImage: NSWorkspace.shared.icon(forFile: photo.url.path))
                                            .resizable().frame(width: 42, height: 42)
                                            .frame(width: 156, height: 112)
                                    } else {
                                        PhotoThumbnail(url: photo.url)
                                    }
                                }
                                    .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 9))
                                    .clipShape(RoundedRectangle(cornerRadius: 9))
                                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(isSelected ? OpsTheme.lilac : OpsTheme.cardStroke, lineWidth: isSelected ? 2 : 1))
                                    .overlay(alignment: .topTrailing) {
                                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 18, weight: .semibold))
                                            .foregroundStyle(isSelected ? OpsTheme.lilac : .white)
                                            .padding(6).background(.black.opacity(0.65), in: Circle()).padding(6)
                                    }
                            }.buttonStyle(.plain)
                                .disabled(lastKept)
                                .accessibilityLabel((isSelected ? "Deselect " : "Select ") + photo.url.lastPathComponent)
                            HStack {
                                Text(isSelected ? "Selected" : photo.id == group.first?.id ? "Suggested keep" : "Keep")
                                    .foregroundStyle(isSelected ? OpsTheme.lilac : OpsTheme.sage)
                                Spacer()
                                Button {
                                    NSWorkspace.shared.activateFileViewerSelecting([photo.url])
                                } label: { Image(systemName: "folder") }
                                    .buttonStyle(.plain).accessibilityLabel("Show in Finder").help("Show in Finder")
                            }.font(.caption.weight(.semibold))
                            Text(photo.url.lastPathComponent).lineLimit(1).truncationMode(.middle).help(photo.url.path)
                            Text(ByteFormat.string(from: photo.bytes)).foregroundStyle(OpsTheme.secondary)
                            if photo.pixelWidth > 0 { Text("\(photo.pixelWidth) × \(photo.pixelHeight)").foregroundStyle(OpsTheme.secondary) }
                            Text(photo.lastOpenedText).lineLimit(1).foregroundStyle(OpsTheme.secondary)
                        }.font(.caption).frame(width: 156, alignment: .leading)
                    }
                }
            }
        }.modifier(GlassCard())
    }

    private func moveSelectedToTrash() {
        let selected = findings.filter { selectedFiles.contains($0.id) }
        if selectedTool == "Similar photos" {
            let affectedGroups = photoGroups.filter { $0.contains { selectedFiles.contains($0.id) } }
            guard affectedGroups.allSatisfy({ group in
                group.contains { photo in
                    !selectedFiles.contains(photo.id)
                        && photo.url.resolvingSymlinksInPath().path == photo.id
                        && (try? photo.url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
                }
            }) else {
                trashMessage = "Keep one available photo in each group. Scan again if files have moved."
                return
            }
        }
        if selectedTool == "Duplicates" {
            let selectedPaths = Set(selected.map(\.id))
            let affected = Set(selected.compactMap(\.duplicateHash))
            let groups = Dictionary(grouping: findings.filter { $0.duplicateHash != nil }, by: { $0.duplicateHash! })
            guard groups.filter({ affected.contains($0.key) }).values.allSatisfy({ group in group.contains { !selectedPaths.contains($0.id) && StorageFinding.fileHash($0.url) == $0.duplicateHash } }) else {
                trashMessage = "Keep at least one copy in each group."
                return
            }
        }
        let batch = RemovalBatch(title: selectedTool ?? "Advanced tools")
        var moved: [TrashRecord] = []
        var failures = 0
        for item in selected {
            do {
                guard !ScanContext.isExcluded(item.id, exclusions: settings.preferences.excludedPaths),
                      item.url.resolvingSymlinksInPath().path == item.url.path else { failures += 1; continue }
                if selectedTool == "Privacy" {
                    let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
                    if (item.id.contains("/Caches/Google/Chrome/") && running.contains("com.google.Chrome")) ||
                        (item.id.contains("/Caches/com.apple.Safari/") && running.contains("com.apple.Safari")) { failures += 1; continue }
                }
                if selectedTool == "App uninstaller" {
                    guard !settings.preferences.excludedPaths.contains(where: { ScanContext.isExcluded($0, exclusions: [item.id]) }) else { failures += 1; continue }
                    let roots = [URL(fileURLWithPath: "/Applications"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
                    if let owner = item.owner {
                        guard StorageFinding.supportURLs(for: owner).contains(item.url),
                              !NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == owner })
                        else { failures += 1; continue }
                    } else {
                    guard roots.contains(where: { $0.path == item.url.deletingLastPathComponent().path }),
                          item.url.resolvingSymlinksInPath().path == item.url.path,
                          item.url.pathExtension == "app", Bundle(url: item.url) != nil,
                          item.url != Bundle.main.bundleURL,
                          !NSWorkspace.shared.runningApplications.contains(where: { $0.bundleURL == item.url })
                    else { failures += 1; continue }
                    }
                } else {
                let values = try item.url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true,
                      Int64(values.fileSize ?? -1) == item.bytes,
                      values.contentModificationDate == item.modified,
                      item.duplicateHash == nil || StorageFinding.fileHash(item.url) == item.duplicateHash else {
                    failures += 1
                    continue
                }
                }
                moved.append(try RemovalHistory.shared.move(item.url, batch: batch))
            } catch { failures += 1 }
        }

        let movedPaths = Set(moved.map { $0.original.path })
        findings.removeAll { movedPaths.contains($0.id) }
        selectedFiles.subtract(movedPaths)
        trashMessage = "\(moved.count) moved to Trash" + (failures > 0 ? " · \(failures) skipped or failed" : "")
    }

    private func cardSummary(_ name: String, fallback: String) -> String {
        guard let full = summaries[name] else { return fallback }
        let headline = full.components(separatedBy: .newlines).first ?? full
        if name == "Security" { return headline.replacingOccurrences(of: " · 0 unavailable", with: "") }
        if name == "App updates" {
            return headline.replacingOccurrences(of: " · 0 Homebrew", with: "")
                .replacingOccurrences(of: " · 0 lookups unavailable", with: "")
        }
        return headline
    }

    private func toolColor(_ name: String) -> Color {
        switch name {
        case "System data", "Storage map": return OpsTheme.sage
        case "Large files", "Duplicates", "Similar photos": return OpsTheme.lilac
        case "App uninstaller", "App updates", "Extensions": return OpsTheme.sand
        case "Security", "Malware scan", "Privacy": return OpsTheme.sky
        default: return OpsTheme.sage
        }
    }

    private nonisolated func runSecurityCheck(_ executable: String, _ arguments: [String]) -> String {
        let result = CommandResult.run(executable, arguments)
        return result.status == 0 && !result.text.isEmpty ? result.text : "Unavailable"
    }

    private func scan(_ name: String) {
        scanID = UUID()
        fileSearch = ""
        scanning = false
        findings = []
        pendingEviction = nil
        confirmTrash = false
        selectedFiles.removeAll()
        trashMessage = ""
        securityResults = []
        if name == "Security" {
            scanning = true
            let requestID = scanID
            scanMessage = "Checking macOS protection settings…"
            Task {
                let checks = await Task.detached(priority: .userInitiated) {
                    [
                        ("FileVault", runSecurityCheck("/usr/bin/fdesetup", ["status"])),
                        ("System Integrity Protection", runSecurityCheck("/usr/bin/csrutil", ["status"])),
                        ("XProtect", runSecurityCheck("/usr/bin/xprotect", ["status"])),
                        ("Gatekeeper", runSecurityCheck("/usr/sbin/spctl", ["--status"])),
                        ("Application firewall", runSecurityCheck("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"]))
                    ]
                }.value
                guard scanID == requestID else { return }
                securityResults = checks
                let attention = checks.filter { $0.1.localizedCaseInsensitiveContains("disabled") || $0.1.contains("FileVault is Off") }.count
                summaries["Security"] = "\(attention) to review · \(checks.filter { $0.1 == "Unavailable" }.count) unavailable"
                remember("Security")
                scanMessage = "Reported by macOS. Open System Settings to change protections."
                scanning = false
            }
            return
        }
        if MacUtilities.names.contains(name) {
            scanMessage = tools.first { $0.0 == name }?.2 ?? ""
            return
        }
        scanning = true
        scanID = UUID()
        let requestID = scanID
        scanMessage = "Scanning accessible locations…"
        Task {
            let folder = mapFolder
            let exclusions = settings.preferences.excludedPaths
            let strict = strictPhotos
            let results = await Task.detached(priority: .userInitiated) { StorageFinding.scan(name, strictPhotos: strict, folder: folder, exclusions: exclusions) }.value
            guard scanID == requestID else { return }
            findings = results.items.filter { !ScanContext.isExcluded($0.id, exclusions: exclusions) }
            scanMessage = results.message
            if name != "Storage map" || folder == nil {
                bars[name] = OverviewMetrics.segments(name, findings)
                UserDefaults.standard.set(bars, forKey: "overview.bars")
                summaries[name] = name == "Startup items" ? OverviewMetrics.startup(findings) : OverviewMetrics.summary(name, findings)
                remember(name)
            }
            scanning = false
        }
    }
}

private struct PhotoThumbnail: View {
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit) }
            else { Image(systemName: "photo").foregroundStyle(OpsTheme.mint) }
        }
        .frame(width: 156, height: 112)
        .task(id: url) {
            let sourceURL = url
            image = await Task.detached(priority: .utility) {
                guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil) else { return nil as CGImage? }
                return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 320
                ] as CFDictionary)
            }.value
        }
    }
}
