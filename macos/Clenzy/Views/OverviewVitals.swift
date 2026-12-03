import SwiftUI
import AppKit

struct OverviewVitals: View {
    @ObservedObject var model: MainViewModel

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
            tile("Storage used", "internaldrive", OpsTheme.sky, model.health.disk.map { ByteCountFormatter.string(fromByteCount: $0.usedBytes, countStyle: .decimal) })
            tile("Battery life", "battery.75percent", OpsTheme.sage, model.health.battery?.timeRemaining)
            tile("Battery health", "heart.fill", OpsTheme.sage, model.health.battery?.healthFraction.map { "\(Int($0 * 100))%" } ?? model.health.battery?.health)
            tile("Memory", "memorychip", OpsTheme.lilac, ByteFormat.string(from: Int64(model.memory.usedBytes)))
            tile("Running apps", "square.stack.3d.up", OpsTheme.sand, String(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.count))
        }
    }
    private func tile(_ title: String, _ icon: String, _ tint: Color, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) { Image(systemName: icon).foregroundStyle(tint); Text(title).foregroundStyle(OpsTheme.secondary) }.font(.caption)
            Text(value ?? "Unavailable").font(.system(.headline, design: .rounded)).lineLimit(1).minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 64, maxHeight: 64, alignment: .leading)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(tint.opacity(0.32)))
    }
}
