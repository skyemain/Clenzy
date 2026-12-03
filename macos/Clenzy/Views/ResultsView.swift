import SwiftUI

struct ResultsView: View {
    @State private var showUndo = false
    let result: CleanRunResult

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: (result.blockedModuleCount > 0 || !result.record.errors.isEmpty) ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .foregroundStyle((result.blockedModuleCount > 0 || !result.record.errors.isEmpty) ? OpsTheme.amber : OpsTheme.mint)
                Text(result.completionTitle)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(result.record.amountLabel + " · " + ByteFormat.string(from: result.record.deletedBytes))
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundStyle(OpsTheme.mint)
            }
            if let delta = result.record.observedFreeDelta, !result.record.dryRun {
                Text("Volume free-space change: " + (delta < 0 ? "−" : "+") + ByteFormat.string(from: abs(delta)) + " (includes other Mac activity)").font(.caption)
            }
            if let batch = result.record.removalBatch, !result.record.dryRun, result.record.deletedCount > 0 {
                Button("Put Back…") { showUndo.toggle() }
                if showUndo { RecentlyRemovedView(batchID: batch.id) }
            }
            if result.blockedModuleCount > 0 {
                Text("\(result.blockedModuleCount) cleaning targets blocked · open Settings → Cleaning access")
                    .font(.system(size: 11)).foregroundStyle(OpsTheme.amber)
            }
            HStack(spacing: 12) {
                Text("\(result.record.deletedCount) files")
                Text("\(result.record.errors.count) errors")
                Spacer(minLength: 0)
                Text(String(format: "%.1f s", result.record.duration))
            }
            .font(.system(size: 10, design: .monospaced)).foregroundStyle(OpsTheme.secondary)
        }
        .modifier(GlassCard())
        .accessibilityElement(children: .combine)
    }
}

struct RecentlyRemovedView: View {
    var batchID: UUID? = nil
    @State private var records: [TrashRecord] = []
    @State private var message = ""
    private var groups: [[TrashRecord]] {
        Dictionary(grouping: records, by: { $0.batch?.id }).values.sorted {
            ($0.first?.batch?.date ?? .distantPast) > ($1.first?.batch?.date ?? .distantPast)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recently removed").font(.headline)
            Text("Files remain on disk until Trash is emptied. Put Back restores their original locations.").font(.caption)
            if records.isEmpty { Text("No recorded items to restore.").font(.caption) }
            ForEach(groups, id: \.first?.trashed) { group in
                HStack {
                    Text(group.first?.batch?.title ?? "Earlier removals").bold()
                    if let date = group.first?.batch?.date { Text(date.formatted()).font(.caption) }
                    Spacer()
                    Button("Put Back (\(group.count))") { restore(group) }
                }
                DisclosureGroup("Files") {
                    ScrollView {
                        LazyVStack {
                            ForEach(group, id: \.trashed) { record in
                                HStack {
                                    Text(record.original.path).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Button("Put Back") { restore([record]) }
                                }.font(.caption)
                            }
                        }
                    }.frame(maxHeight: 130)
                }
            }
            if !message.isEmpty { Text(message).font(.caption) }
        }.modifier(GlassCard()).onAppear { reload() }
    }

    private func reload() {
        do { records = try RemovalHistory.shared.load().filter { batchID == nil || $0.batch?.id == batchID } }
        catch { message = error.localizedDescription }
    }

    private func restore(_ items: [TrashRecord]) {
        var restored = 0
        var failure = ""
        for item in items {
            do { try RemovalHistory.shared.restore(item); restored += 1 }
            catch { failure = error.localizedDescription }
        }
        message = "\(restored) restored." + (failure.isEmpty ? "" : " " + failure)
        reload()
    }
}
