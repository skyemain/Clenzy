import SwiftUI

struct ScanDetailsView: View {
    @ObservedObject var model: MainViewModel
    var overviewPlan = false
    var optionalFindings: [String: String] = [:]
    var leave: (() -> Void)? = nil
    var startCleanup: (() -> Void)? = nil
    var openFinding: ((String) -> Void)? = nil
    @EnvironmentObject private var settings: SettingsViewModel
    @State private var selected = Set<String>()
    @State private var omitted = Set<String>()
    @State private var confirmTrash = false

    private var eligible: [ModuleEstimate] {
        model.estimates.filter {
            if $0.id == "trash" || $0.fileCount == 0 { return false }
            if $0.status == .ready { return true }
            if case .skipped = $0.status { return $0.id == "chrome" || $0.id == "safari" }
            return false
        }
    }

    private var eligibleIDs: Set<String> { Set(eligible.map(\.id)) }

    private var reviewOnly: [ModuleEstimate] {
        model.estimates.filter { !eligibleIDs.contains($0.id) }
    }

    private var chosenFiles: [ReviewedFile] {
        eligible.filter { selected.contains($0.id) }.flatMap(\.reviewedFiles).filter { !omitted.contains($0.path) }
    }

    private var selectedBytes: Int64 {
        chosenFiles.reduce(0) { $0 + $1.bytes }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(overviewPlan ? "Your scan plan" : model.reviewingBrowsers ? "Browser cleanup" : "Cleanup review").font(.title2.bold())
                    Text("Expand a group to choose individual files. Eligibility is checked again before removal.")
                        .font(.caption).foregroundStyle(OpsTheme.secondary)
                }
                Spacer()
                Button(selected.isEmpty ? "Select all eligible" : "Clear selection") {
                    omitted.removeAll()
                    selected = selected.isEmpty ? eligibleIDs : []
                }.disabled(eligible.isEmpty)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("How this scan adds up").font(.headline)
                        summary("Eligible now", model.estimates.filter { $0.status == .ready && $0.id != "trash" })
                        summary("After quitting a browser", eligible.filter { $0.status != .ready })
                        summary("Review only", model.estimates.filter { if case .unsupported = $0.status { return true }; return false })
                        Text("Kept by age rules · " + ByteFormat.string(from: model.estimates.reduce(0) { $0 + $1.recentBytes }))
                        let denied = model.estimates.filter { if case .unavailable = $0.status { return true }; return false }
                        if !denied.isEmpty { Text("Access limited · " + denied.map(\.title).joined(separator: ", ") + ". Inaccessible bytes are unknown.") }
                        ForEach(settings.preferences.excludedPaths, id: \.self) { path in Text("Excluded · " + path) }
                    }.font(.caption).modifier(GlassCard())
                    if overviewPlan {
                        DisclosureGroup("Optional findings · review separately") {
                            ForEach(optionalFindings.keys.sorted(), id: \.self) { name in
                                Button { openFinding?(name) } label: {
                                    HStack { Text(name); Spacer(); Text(optionalFindings[name] ?? "").font(.caption).lineLimit(2); Image(systemName: "chevron.right") }
                                }
                            }
                        }.modifier(GlassCard())
                    }
                    Text("Eligible groups").font(.headline)
                    if eligible.isEmpty { Text("No eligible files in this scan.").foregroundStyle(OpsTheme.secondary) }
                    ForEach(eligible) { row($0, selectable: true) }
                    if !reviewOnly.isEmpty {
                        Text("Other findings").font(.headline).padding(.top, 8)
                        ForEach(reviewOnly) { row($0, selectable: false) }
                    }
                }
            }
            if confirmTrash {
                HStack {
                    Text("Permanently delete eligible files already in Trash?")
                    Spacer()
                    Button("Cancel") { confirmTrash = false }
                    Button("Empty Trash", role: .destructive) {
                        startCleanup?(); model.cleanFromReview(selectedModuleIDs: ["trash"], emptyTrash: true)
                    }
                }.modifier(GlassCard())
            }
            HStack {
                Button(overviewPlan ? "Back to Overview" : "Home") { if let leave { leave() } else { model.showDetails = false } }
                if model.estimates.contains(where: { $0.id == "trash" && $0.isActionable }) {
                    Button("Empty Trash…") { confirmTrash = true }.disabled(confirmTrash)
                }
                Spacer()
                Text("\(chosenFiles.count) files selected · " + ByteFormat.string(from: selectedBytes))
                    .font(.caption.monospacedDigit()).foregroundStyle(OpsTheme.secondary)
                Button("Clean selected") { startCleanup?(); model.cleanFromReview(selectedModuleIDs: Set(eligible.filter { selected.contains($0.id) && $0.reviewedFiles.contains { !omitted.contains($0.path) } }.map(\.id)), reviewedFiles: chosenFiles) }
                    .buttonStyle(.borderedProminent).tint(OpsTheme.mintDeep)
                    .disabled(chosenFiles.isEmpty || confirmTrash)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ClenzyBackground())
        .foregroundStyle(OpsTheme.text)
        .onAppear { selected = eligibleIDs }
        .onChange(of: eligibleIDs) { selected = $0 }
    }

    private func summary(_ label: String, _ rows: [ModuleEstimate]) -> some View {
        Text(label + " · " + ByteFormat.string(from: rows.reduce(0) { $0 + $1.byteCount }))
    }

    private func row(_ estimate: ModuleEstimate, selectable: Bool) -> some View {
        DisclosureGroup {
            LazyVStack(alignment: .leading, spacing: 4) {
                if selectable {
                    ForEach(estimate.reviewedFiles, id: \.path) { file in
                        Toggle(isOn: Binding(get: { selected.contains(estimate.id) && !omitted.contains(file.path) }, set: { enabled in
                            if enabled {
                                if selected.insert(estimate.id).inserted { omitted.formUnion(estimate.reviewedFiles.map(\.path)) }
                                omitted.remove(file.path)
                            } else { omitted.insert(file.path) }
                        })) {
                            Text(file.path).font(.caption).lineLimit(1).truncationMode(.middle).help(file.path)
                        }.toggleStyle(.checkbox)
                    }
                } else {
                ForEach(estimate.samplePaths, id: \.self) { path in
                    Text(path).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled).help(path)
                }
                if estimate.fileCount > estimate.samplePaths.count {
                    Text("Showing a sample of \(estimate.fileCount) files.").font(.caption2)
                }
                }
            }.foregroundStyle(OpsTheme.secondary).padding(.top, 5)
        } label: {
            HStack(spacing: 12) {
                if selectable {
                    Toggle("Select " + estimate.title, isOn: Binding(
                        get: { selected.contains(estimate.id) },
                        set: { if $0 { selected.insert(estimate.id); omitted.subtract(estimate.reviewedFiles.map(\.path)) } else { selected.remove(estimate.id) } }
                    )).labelsHidden().toggleStyle(.checkbox)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(estimate.title).font(.headline)
                    if let path = estimate.sourcePath { Text(path).lineLimit(1).truncationMode(.middle).font(.caption2) }
                    if estimate.recentBytes > 0 { Text(ByteFormat.string(from: estimate.recentBytes) + " kept by age rule").font(.caption2) }
                    Text(status(estimate)).font(.caption).foregroundStyle(OpsTheme.secondary)
                }
                Spacer()
                Text(size(estimate)).monospacedDigit().foregroundStyle(OpsTheme.mint)
            }
        }.modifier(GlassCard())
    }

    private func size(_ estimate: ModuleEstimate) -> String {
        if case .unavailable = estimate.status {
            return estimate.byteCount > 0 ? ByteFormat.string(from: estimate.byteCount) + " measured" : "Unavailable"
        }
        return ByteFormat.string(from: estimate.byteCount)
    }

    private func status(_ estimate: ModuleEstimate) -> String {
        switch estimate.status {
        case .ready:
            if estimate.id == "trash" { return "Empty separately to permanently remove eligible files." }
            return estimate.fileCount == 0 ? "Nothing to remove" : "\(estimate.fileCount) files"
        case .skipped(let text):
            if estimate.id == "safari" || estimate.id == "chrome", estimate.fileCount > 0 {
                return "Clenzy will ask the browser to quit normally before cleaning its cache."
            }
            return text
        case .unsupported(let text), .unavailable(let text): return text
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
