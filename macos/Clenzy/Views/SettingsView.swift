import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsViewModel
    @State private var exclusion = ""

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
                Text(loginText).font(.caption).foregroundStyle(OpsTheme.secondary)
            }
            settingsGroup("Cleaning") {
                Toggle("User temporary files", isOn: binding(\.cleanTemporaryFiles))
                Toggle("Supported user caches", isOn: binding(\.cleanUserCaches))
                Text("System Junk includes home Trash and removes temporary files (including hidden files) older than 24 hours; Help Viewer, Spotlight suggestions, Tips and loose cache files older than 7 days; and diagnostic reports and archived, rotated logs older than 30 days. Documents outside Trash and application data stay.")
                    .font(.caption).foregroundStyle(OpsTheme.secondary)
                Toggle("Old reports and archived logs", isOn: binding(\.cleanDiagnosticReports))
                Toggle("Chrome safe cache", isOn: binding(\.cleanChrome))
                Toggle("Safari safe cache", isOn: binding(\.cleanSafari))
                Text("Safari cleaning removes the web cache, including the WebKit network cache. History, bookmarks, cookies, and passwords stay. If the Safari row says access is blocked, turn on Full Disk Access for Clenzy.")
                    .font(.caption).foregroundStyle(OpsTheme.secondary)
                Text("Manual Clean includes eligible home Trash files in System Junk and permanently deletes them. Login cleaning never touches Trash. Excluded, protected and inaccessible items stay.")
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
