import AppKit
import Carbon.HIToolbox
import Combine
import UserNotifications
import SwiftUI

@MainActor
final class AppContainer: ObservableObject {
    let settings: SettingsViewModel
    let main: MainViewModel
    @Published var updateReminder: String?
    private var checkingForUpdate = false
    private let shortcut = OpenWindowShortcut()
    private var subscriptions = Set<AnyCancellable>()

    init(settings: SettingsViewModel, main: MainViewModel) {
        self.settings = settings
        self.main = main
        shortcut.update()
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .sink { [weak self] _ in self?.shortcut.update() }.store(in: &subscriptions)
        Timer.publish(every: 60, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            self?.checkSchedule()
        }.store(in: &subscriptions)
        settings.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &subscriptions)
        main.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &subscriptions)
    }
    func checkForUpdateOnLaunch() {
        guard !checkingForUpdate else { return }
        checkingForUpdate = true
        Task {
            defer { checkingForUpdate = false }
            let defaults = UserDefaults.standard
            let now = Date()
            let lastCheck = defaults.object(forKey: "updates.v3.lastAutomaticCheck") as? Date ?? .distantPast
            if now.timeIntervalSince(lastCheck) >= 86400 {
                do {
                    let api = URL(string: "https://api.github.com/repos/skyemain/Clenzy/commits/mac")!
                    let (commitData, commitResponse) = try await URLSession.shared.data(for: URLRequest(url: api, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
                    guard (commitResponse as? HTTPURLResponse)?.statusCode == 200,
                          let commit = try JSONSerialization.jsonObject(with: commitData) as? [String: Any],
                          let sha = commit["sha"] as? String,
                          sha.range(of: #"^[a-f0-9]{40}$"#, options: .regularExpression) != nil else { return }
                    let url = URL(string: "https://raw.githubusercontent.com/skyemain/Clenzy/" + sha + "/macos/release/README.txt")!
                    let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
                    guard (response as? HTTPURLResponse)?.statusCode == 200,
                          let line = String(data: data, encoding: .utf8)?.components(separatedBy: .newlines).first,
                          let match = line.range(of: #"^Clenzy [0-9]+\.[0-9]+\.[0-9]+"#, options: .regularExpression) else { return }
                    defaults.set(line[match].replacingOccurrences(of: "Clenzy ", with: ""), forKey: "updates.v3.latestVersion")
                    defaults.set(now, forKey: "updates.v3.lastAutomaticCheck")
                } catch { return }
            }
            guard let latest = defaults.string(forKey: "updates.v3.latestVersion"),
                  let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
                  latest.compare(current, options: .numeric) == .orderedDescending else { return }
            let dismissed = defaults.object(forKey: "updates.v2.remindAfter") as? Date ?? .distantPast
            if now >= dismissed { updateReminder = latest }
        }
    }

    func postponeUpdate() {
        UserDefaults.standard.set(Date().addingTimeInterval(7 * 86400), forKey: "updates.v2.remindAfter")
        updateReminder = nil
    }

    private var measuring = false

    private func checkSchedule() {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "monitor.lowSpace"), let available = DiskHealthService.snapshot()?.availableBytes {
            if available < 10_000_000_000 && !defaults.bool(forKey: "monitor.warned") {
                let content = UNMutableNotificationContent()
                content.title = "Mac storage is low"
                content.body = ByteFormat.string(from: available) + " available"
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "low-storage", content: content, trigger: nil))
                defaults.set(true, forKey: "monitor.warned")
            } else if available >= 10_000_000_000 { defaults.removeObject(forKey: "monitor.warned") }
        }
        guard defaults.bool(forKey: "monitor.daily"), !measuring, main.phase != .working,
              Date().timeIntervalSince1970 - defaults.double(forKey: "monitor.lastScan") >= 86400 else { return }
        measuring = true
        Task {
            defer { measuring = false }
            if let result = try? await main.overviewCleanup() {
                defaults.set(Date().timeIntervalSince1970, forKey: "monitor.lastScan")
                defaults.set(Date().formatted() + " · " + ByteFormat.string(from: result.bytes) + " eligible", forKey: "monitor.result")
            }
        }
    }
}

@main
struct ClenzyApp: App {
    @NSApplicationDelegateAdaptor(AppLifecycleDelegate.self) private var lifecycle
    @StateObject private var container: AppContainer

    init() {
        let settings = SettingsViewModel()
        let main = MainViewModel(settings: settings)
        _container = StateObject(wrappedValue: AppContainer(settings: settings, main: main))
    }

    private var initialWindowSize: CGSize {
        let available = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1200, height: 820)
        let width = min(1160, available.width - 40, (available.height - 28) * 1160 / 780)
        return CGSize(width: max(952, width), height: max(640, width * 780 / 1160))
    }

    var body: some Scene {
        WindowGroup {
            MainView(model: container.main)
                .environmentObject(container.settings)
                .frame(minWidth: 920, minHeight: 640)
                .background(WindowProportions())
                .preferredColorScheme(colorScheme)
                .task { container.checkForUpdateOnLaunch() }
                .overlay(alignment: .bottomTrailing) {
                    if let version = container.updateReminder, !container.main.showSettings {
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.down.circle.fill").foregroundStyle(OpsTheme.mint)
                            Text("Clenzy " + version + " available").font(.callout.weight(.semibold))
                            Button("Update") {
                                container.updateReminder = nil
                                UserDefaults.standard.set(true, forKey: "updates.installWhenSettingsOpen")
                                container.main.openSettings()
                            }.buttonStyle(.borderedProminent).tint(OpsTheme.mintDeep)
                            Button {
                                container.postponeUpdate()
                            } label: {
                                Image(systemName: "xmark")
                            }.buttonStyle(.plain).help("Remind me in 7 days")
                        }
                        .padding(12)
                        .background(OpsTheme.card, in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(OpsTheme.cardStroke))
                        .shadow(radius: 8)
                        .padding(20)
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(initialWindowSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { container.main.openSettings() }
                    .keyboardShortcut(",", modifiers: .command)
            }
        }

        MenuBarExtra("Clenzy", systemImage: "circle.hexagongrid", isInserted: menuBarInserted) {
            if let disk = DiskHealthService.snapshot() {
                Text(ByteFormat.string(from: disk.availableBytes) + " available")
            }
            Text(ByteFormat.string(from: Int64(container.main.memory.usedBytes)) + " memory used")
            Button("Open Clenzy") {
                NSApp.activate(ignoringOtherApps: true)
            }
            Button("Quit") { NSApp.terminate(nil) }
        }
    }

    private var menuBarInserted: Binding<Bool> {
        Binding(
            get: { container.settings.preferences.showMenuBarIcon },
            set: { value in container.settings.setMenuBarVisible(value) }
        )
    }

    private var colorScheme: ColorScheme? {
        switch container.settings.preferences.theme {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }
}

private struct WindowProportions: NSViewRepresentable {
    final class Anchor: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.contentAspectRatio = NSSize(width: 1160, height: 780)
        }
    }
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ nsView: Anchor, context: Context) {}
}

private final class OpenWindowShortcut {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var configured: Bool?

    func update() {
        let enabled = UserDefaults.standard.bool(forKey: "monitor.shortcut")
        guard configured != enabled else { return }
        configured = enabled
        if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
        guard enabled else { return }
        if handler == nil {
            var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var id = EventHotKeyID()
                guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr, id.signature == 0x434C4E5A else { return OSStatus(eventNotHandledErr) }
                DispatchQueue.main.async {
                    NSApp.activate(ignoringOtherApps: true)
                    NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
                }
                return noErr
            }, 1, &event, nil, &handler)
        }
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_C), UInt32(controlKey | optionKey | cmdKey),
            EventHotKeyID(signature: 0x434C4E5A, id: 1), GetApplicationEventTarget(), 0, &hotKey)
        if status != noErr { UserDefaults.standard.set(false, forKey: "monitor.shortcut") }
    }

    deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }
}
