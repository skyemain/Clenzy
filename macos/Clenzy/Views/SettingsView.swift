import SwiftUI
import AppKit
import CryptoKit

struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsViewModel
    @AppStorage("moveCleanupToTrash") private var reversible = true
    @AppStorage("monitor.shortcut") private var shortcut = false
    @State private var showRemoved = false
    @State private var exclusion = ""
    @State private var updateMessage = ""
    @State private var updateBusy = false
    @State private var availableVersion: String?
    @State private var updateCommit: String?
    @State private var updateHash: String?

    var body: some View {
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            settingsGroup("General") {
                Toggle("Start at login", isOn: binding(\.startAtLogin))
                Toggle("Automatically clean at login", isOn: binding(\.cleanAtLogin))
                Toggle("Show login countdown", isOn: binding(\.showLoginCountdown))
                Toggle("Show completion result", isOn: binding(\.showCompletionResult))
                Toggle("Close the window after an automatic clean", isOn: binding(\.closeAfterAutoClean))
                Picker("Theme", selection: binding(\.theme)) {
                    Text("System").tag(AppTheme.system)
                    Text("Dark").tag(AppTheme.dark)
                    Text("Light").tag(AppTheme.light)
                }
                Toggle("Show menu bar icon", isOn: binding(\.showMenuBarIcon))
                Toggle("Open Clenzy with ⌃⌥⌘C", isOn: $shortcut)
                Text(loginText).font(.caption).foregroundStyle(OpsTheme.secondary)
            }
            settingsGroup("Clenzy updates") {
                Text("Installed version " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown"))
                    .font(.caption).foregroundStyle(OpsTheme.secondary)
                HStack {
                    Button(updateBusy ? "Checking…" : "Check for updates") { checkForUpdate() }.disabled(updateBusy)
                    if availableVersion != nil {
                        Button("Download update") { downloadUpdate() }.disabled(updateBusy)
                    }
                }
                if !updateMessage.isEmpty { Text(updateMessage).font(.caption).foregroundStyle(OpsTheme.secondary) }
            }
            settingsGroup("Cleaning") {
                Toggle("Move cleanup files to Trash", isOn: $reversible)
                Text(reversible ? "Put files back from Recently removed until Trash is emptied." : "Clean permanently deletes eligible files.").font(.caption)
                Button("Recently removed") { showRemoved.toggle() }
                if showRemoved { RecentlyRemovedView() }
                Toggle("User temporary files", isOn: binding(\.cleanTemporaryFiles))
                Toggle("Supported user caches", isOn: binding(\.cleanUserCaches))
                Text("System Junk covers eligible temporary files, supported service caches, loose cache files and older diagnostic reports and rotated logs. Age limits vary by category.")
                    .font(.caption).foregroundStyle(OpsTheme.secondary)
                Toggle("Old reports and archived logs", isOn: binding(\.cleanDiagnosticReports))
                Toggle("Chrome safe cache", isOn: binding(\.cleanChrome))
                Toggle("Safari safe cache", isOn: binding(\.cleanSafari))
                Text("Safari cleaning removes the web cache, including the WebKit network cache. History, bookmarks, cookies, and passwords stay. If the Safari row says access is blocked, turn on Full Disk Access for Clenzy.")
                    .font(.caption).foregroundStyle(OpsTheme.secondary)
                Text("Use Empty Trash in the cleanup review to permanently delete eligible Trash files. Quick Clean and login cleaning leave Trash alone.")
                    .font(.caption).foregroundStyle(OpsTheme.secondary)
                Toggle("Xcode DerivedData", isOn: binding(\.cleanXcodeDerivedData))
                Text("Open Privacy in Overview to review browsing history and cookies separately.")
                    .font(.caption).foregroundStyle(OpsTheme.secondary)
            }
            settingsGroup("Advanced") {
                Toggle("Review before cleaning", isOn: binding(\.reviewBeforeCleaning))
                Toggle("Dry run", isOn: binding(\.dryRun))
                Text("Dry run changes nothing and reports what a clean would remove.")
                    .font(.caption).foregroundStyle(OpsTheme.secondary)
                HStack {
                    TextField("Folder to exclude", text: $exclusion)
                    Button("Add") {
                        settings.addExclusion(exclusion)
                        exclusion = ""
                    }
                }
                ForEach(settings.preferences.excludedPaths, id: \.self) { path in
                    HStack {
                        Text(path).lineLimit(1)
                        Spacer()
                        Button("Remove") { settings.removeExclusion(path) }
                    }
                }
                Button("Reset settings") { settings.reset() }
            }
            if !settings.message.isEmpty {
                Text(settings.message).foregroundStyle(.orange)
            }
        }
        }
        .toggleStyle(.switch)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func checkForUpdate() {
        updateBusy = true
        availableVersion = nil
        updateCommit = nil
        updateHash = nil
        updateMessage = "Checking for updates…"
        Task {
            do {
                let api = URL(string: "https://api.github.com/repos/skyemain/Clenzy/commits/mac")!
                let (commitData, response) = try await URLSession.shared.data(for: URLRequest(url: api, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
                guard (response as? HTTPURLResponse)?.statusCode == 200,
                      let json = try JSONSerialization.jsonObject(with: commitData) as? [String: Any],
                      let sha = json["sha"] as? String, sha.range(of: #"^[a-f0-9]{40}$"#, options: .regularExpression) != nil else {
                    throw URLError(.badServerResponse)
                }
                let base = "https://raw.githubusercontent.com/skyemain/Clenzy/" + sha + "/macos/release/"
                async let readmeResponse = URLSession.shared.data(for: URLRequest(url: URL(string: base + "README.txt")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
                async let sumsResponse = URLSession.shared.data(for: URLRequest(url: URL(string: base + "SHA256SUMS.txt")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
                let (readme, readmeHTTP) = try await readmeResponse
                let (sums, sumsHTTP) = try await sumsResponse
                guard (readmeHTTP as? HTTPURLResponse)?.statusCode == 200, (sumsHTTP as? HTTPURLResponse)?.statusCode == 200,
                      let firstLine = String(data: readme, encoding: .utf8)?.components(separatedBy: .newlines).first,
                      let match = firstLine.range(of: #"^Clenzy [0-9]+\.[0-9]+\.[0-9]+"#, options: .regularExpression),
                      let checksums = String(data: sums, encoding: .utf8),
                      let line = checksums.components(separatedBy: .newlines).first(where: { $0.hasSuffix("  Clenzy-latest-mac-universal.dmg") }),
                      let hash = line.split(separator: " ").first, hash.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil else {
                    throw URLError(.cannotParseResponse)
                }
                let latest = firstLine[match].replacingOccurrences(of: "Clenzy ", with: "")
                let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
                if latest.compare(current, options: .numeric) == .orderedDescending {
                    availableVersion = latest
                    updateCommit = sha
                    updateHash = String(hash)
                    updateMessage = "Version " + latest + " is available."
                } else {
                    updateMessage = "Clenzy is up to date."
                }
            } catch { updateMessage = "Couldn’t check for updates. Check your connection and try again." }
            updateBusy = false
        }
    }

    private func downloadUpdate() {
        guard let sha = updateCommit, let expected = updateHash, let version = availableVersion else { return }
        updateBusy = true
        updateMessage = "Downloading version " + version + "…"
        Task {
            do {
                let url = URL(string: "https://raw.githubusercontent.com/skyemain/Clenzy/" + sha + "/macos/release/Clenzy-latest-mac-universal.dmg")!
                let (temporary, response) = try await URLSession.shared.download(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120))
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let data = try Data(contentsOf: temporary)
                let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                guard digest == expected else { throw URLError(.cannotDecodeContentData) }
                let destination = FileManager.default.temporaryDirectory.appendingPathComponent("Clenzy-" + version + ".dmg")
                try data.write(to: destination, options: .atomic)
                guard NSWorkspace.shared.open(destination) else { throw URLError(.cannotOpenFile) }
                updateMessage = "Update opened. Drag Clenzy to Applications and replace the existing app."
            } catch { updateMessage = "Couldn’t download or verify the update. Try again." }
            updateBusy = false
        }
    }

    private func settingsGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline).foregroundStyle(OpsTheme.mint)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(GlassCard())
    }

    private var loginText: String {
        switch settings.loginState {
        case .enabled: return "Clenzy is registered to open at login."
        case .notRegistered: return "Clenzy does not open at login."
        case .requiresApproval: return "macOS is waiting for you to allow Clenzy in Login Items."
        case .unavailable(let reason): return reason
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<CleaningPreferences, Value>) -> Binding<Value> {
        Binding(
            get: { settings.preferences[keyPath: keyPath] },
            set: { newValue in settings.update { $0[keyPath: keyPath] = newValue } }
        )
    }
}

struct SettingsPanelView: View {
    @ObservedObject var model: MainViewModel
    @EnvironmentObject private var settings: SettingsViewModel

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("[ SETTINGS ]").font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(OpsTheme.mint)
                Spacer()
                Button("Home") { model.showSettings = false }
            }
            TabView(selection: $model.settingsTab) {
                SettingsView().environmentObject(settings)
                    .tabItem { Label("Preferences", systemImage: "slider.horizontal.3") }
                    .tag(MainViewModel.SettingsTab.preferences)
                AccessGuideView(model: model, embedded: true)
                    .tabItem { Label("Cleaning access", systemImage: "lock.shield") }
                    .tag(MainViewModel.SettingsTab.access)
            }
        }
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ClenzyBackground()).foregroundStyle(OpsTheme.text)
    }
}
