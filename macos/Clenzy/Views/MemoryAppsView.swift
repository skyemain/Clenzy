import AppKit
import SwiftUI

struct MemoryAppsView: View {
    @ObservedObject var model: MainViewModel
    @State private var pending: AppMemoryUsage?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("[ MANAGE RAM ]").font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(OpsTheme.mint)
            Text("Review the largest remaining apps.").font(.headline)
            Text("Up to five lowest-RAM Dock apps were asked to quit. Finder and Clenzy stay open. Apps with save dialogs may still be waiting. You can close a large app below, or reduce RAM by closing its unused tabs and documents.")
                .font(.system(size: 12)).foregroundStyle(OpsTheme.secondary)
            ForEach(model.topMemoryApps) { app in
                HStack {
                    Text(app.name).lineLimit(1)
                    Spacer()
                    Text(app.percentText).monospacedDigit().foregroundStyle(OpsTheme.mint)
                    Button("Quit…") { pending = app }
                        .disabled(model.freeingMemory || app.pid == getpid() || app.id == "/System/Library/CoreServices/Finder.app")
                }.modifier(GlassCard())
            }
            if model.topMemoryApps.isEmpty {
                Text("No readable app memory samples yet. Refresh or open Activity Monitor.")
            }
            Text("Percentages are each app’s share of total physical RAM, including readable helpers. Protected processes may be omitted; shared memory and sampling can differ from Activity Monitor.")
                .font(.caption).foregroundStyle(OpsTheme.secondary)
            if !model.memoryNote.isEmpty {
                Text(model.memoryNote).font(.system(size: 12)).foregroundStyle(OpsTheme.mint)
            }
            HStack {
                Button("Refresh") { Task { await model.refreshMemory() } }
                    .disabled(model.freeingMemory)
                Button("Activity Monitor") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
                }
                Spacer()
                Button("Home") { model.showMemoryApps = false }
            }
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(ClenzyBackground()).foregroundStyle(OpsTheme.text)
        .safeAreaInset(edge: .bottom) {
            if let app = pending {
                HStack {
                    Text("Ask " + app.name + " to quit? Save your work first.")
                    Spacer()
                    Button("Cancel") { pending = nil }
                    Button("Quit app") { model.quitMemoryApp(app); pending = nil }
                }.modifier(GlassCard())
            }
        }
    }
}
