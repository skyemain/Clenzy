import SwiftUI

struct ScanDetailsView: View {
    @ObservedObject var model: MainViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(model.reviewingBrowsers ? "Browser cleanup" : "[ PREVIEW ]")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(OpsTheme.mint)
            Text("Review eligible files, access limits, and additional caches. Cleaning re-checks eligibility before removal.")
                .foregroundStyle(OpsTheme.secondary)
                .font(.system(size: 12))
            if model.reviewingBrowsers && model.estimates.isEmpty { Text("Enable Safari or Chrome cleanup in Settings to include its cache.") }
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(model.estimates) { estimate in
                        if estimate.id == model.estimates.first(where: { $0.id.hasPrefix("cache-inventory-") })?.id {
                            Text("Additional app caches · review only").font(.headline)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        HStack(spacing: 14) {
                            Image(systemName: "sparkles")
                                .foregroundStyle(OpsTheme.mint)
                                .frame(width: 32, height: 32)
                                .background(OpsTheme.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(estimate.title).font(.system(size: 13, weight: .semibold))
                                Text(status(estimate)).font(.caption).foregroundStyle(OpsTheme.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 4) {
                                Text(size(estimate)).foregroundStyle(OpsTheme.mint)
                                Text("\(estimate.fileCount) files").font(.caption).foregroundStyle(OpsTheme.secondary)
                            }.monospacedDigit()
                        }.modifier(GlassCard())
                    }
                }
            }
            HStack {
                Button("Home") { model.showDetails = false }
                Spacer()
                Button("Clean") {
                    model.showDetails = false
                    model.cleanFromReview()
                }
                .disabled(model.reviewingBrowsers && model.estimates.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ClenzyBackground())
        .foregroundStyle(OpsTheme.text)
    }

    private func size(_ estimate: ModuleEstimate) -> String {
        if case .unavailable = estimate.status {
            return estimate.byteCount > 0 ? ByteFormat.string(from: estimate.byteCount) + " measured" : "Unavailable"
        }
        return ByteFormat.string(from: estimate.byteCount)
    }

    private func status(_ estimate: ModuleEstimate) -> String {
        switch estimate.status {
        case .ready: return estimate.fileCount == 0 ? "Nothing to remove" : "Ready"
        case .unsupported(let text), .unavailable(let text), .skipped(let text): return text
        }
    }
}

struct HomeMetricsView: View {
    @ObservedObject var model: MainViewModel
    var body: some View {
        HStack(spacing: 12) {
                metric(title: "STORAGE USED", icon: "internaldrive", value: model.health.disk.map { "\(Int(storageFraction($0) * 100))%" } ?? "—",
                    detail: model.health.disk.map { "\(ByteFormat.string(from: $0.availableBytes)) available of \(ByteFormat.string(from: $0.totalBytes))" } ?? "Unavailable",
                    fraction: model.health.disk.map(storageFraction))
                metric(title: "BATTERY TIME LEFT", icon: "battery.75percent", value: model.health.battery?.timeRemaining ?? "—",
                    detail: model.health.battery?.powerState ?? "Reading…", fraction: model.health.battery?.chargeFraction)
                metric(title: "BATTERY HEALTH", icon: "heart", value: model.health.battery?.healthFraction.map { "\(Int($0 * 100))%" } ?? model.health.battery?.health ?? "—",
                    detail: model.health.battery?.healthFraction != nil ? "Estimated maximum capacity" : "Reported by macOS",
                    fraction: model.health.battery?.healthFraction)
        }
        .task {
            while !Task.isCancelled {
                await model.refreshOverview()
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { break }
            }
        }
    }

    private func storageFraction(_ disk: DiskSnapshot) -> Double {
        disk.totalBytes > 0 ? min(1, max(0, Double(disk.usedBytes) / Double(disk.totalBytes))) : 0
    }

    private func metric(title: String, icon: String, value: String, detail: String, fraction: Double?) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Image(systemName: icon).foregroundStyle(OpsTheme.mint)
                Text(title).font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(OpsTheme.secondary)
            }
            Text(value).font(.system(size: 24, weight: .semibold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.65)
            if let fraction {
                ProgressView(value: fraction).tint(OpsTheme.mint)
            } else {
                RoundedRectangle(cornerRadius: 3).fill(OpsTheme.secondary.opacity(0.15)).frame(height: 4)
            }
            Text(detail).font(.system(size: 11)).foregroundStyle(OpsTheme.secondary)
                .lineLimit(2).frame(height: 28, alignment: .top)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16).background(OpsTheme.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(OpsTheme.cardStroke, lineWidth: 1))
    }
}
