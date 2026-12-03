import AppKit
import Combine
import SwiftUI

@MainActor
final class AppContainer: ObservableObject {
    let settings: SettingsViewModel
    let main: MainViewModel
    private var subscriptions = Set<AnyCancellable>()

    init(settings: SettingsViewModel, main: MainViewModel) {
        self.settings = settings
        self.main = main
        settings.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &subscriptions)
        main.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &subscriptions)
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
