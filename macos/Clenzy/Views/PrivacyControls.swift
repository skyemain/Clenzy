import AppKit
import SwiftUI

struct PrivacyControls: View {
    @State private var entries: [BrowserTraceStore] = []
    @State private var browsing: BrowserTraceStore?
    @State private var search = ""
    @State private var rows: [String] = []
    @State private var eraseRow: String?
    @State private var pending: BrowserTraceStore?
    @State private var networks: [String] = []
    @State private var device = ""
    @State private var network: String?
    @State private var note = ""
    var exclusions: [String]
    let rescan: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Button("Find traces") {
                    rescan()
                    loadNetworks()
                    entries = BrowserTraceStore.find().filter { !ScanContext.isExcluded($0.url.path, exclusions: exclusions) }
                    note = entries.isEmpty ? "No accessible browser stores found." : "Quit the browser before clearing a store. Removing cookies can sign you out."
                }

            }
            if !entries.isEmpty || !networks.isEmpty {
                ScrollView {
                    ForEach(entries) { entry in
                        HStack {
                            Text(entry.label)
                            Spacer()
                            Button("Browse entries") { browsing = entry; search = ""; eraseRow = nil; read(entry) }
                            Button("Review whole store") { pending = entry; network = nil }
                        }
                    }
                    ForEach(networks, id: \.self) { name in
                        HStack {
                            Text(name)
                            Spacer()
                            Button("Forget…") { network = name; pending = nil }
                        }
                    }
                }.frame(maxHeight: 115)
            }
            if let store = browsing {
                HStack {
                    TextField("Filter URL or cookie domain", text: $search).onSubmit { read(store) }
                    Button("Search") { read(store) }
                    Button("Done") { browsing = nil; eraseRow = nil }
                }
                ScrollView {
                    LazyVStack(alignment: .leading) {
                        ForEach(rows, id: \.self) { row in
                            HStack { Text(row).lineLimit(1).help(row); Spacer(); Button("Review removal") { eraseRow = row } }
                        }
                    }
                }.frame(height: 90)
                if let row = eraseRow {
                    HStack {
                        Text("Clear " + row + "?").lineLimit(2)
                        Button("Cancel") { eraseRow = nil }
                        Button("Clear entry", role: .destructive) {
                            guard BrowserTraceStore.find().contains(where: { $0.id == store.id }),
                                  store.url.resolvingSymlinksInPath().path == store.url.path,
                                  !ScanContext.isExcluded(store.url.path, exclusions: exclusions),
                                  !NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == store.browser }) else { note = "Quit the browser and check folder access before clearing."; return }
                            do { rows = try TraceRows.query(store: store, search: search, remove: row); eraseRow = nil; note = "Entry cleared locally." }
                            catch { note = error.localizedDescription }
                        }
                    }
                }
            }
            if let entry = pending {
                HStack {
                    Text("Move " + entry.label + " to Trash?")
                    Spacer()
                    Button("Cancel") { pending = nil }
                    Button("Clear store", role: .destructive) {
                        pending = nil
                        do {
                            try entry.clear(exclusions: exclusions)
                            entries.removeAll { $0.id == entry.id }
                            note = "Moved browser data to Trash."
                        } catch { note = error.localizedDescription }
                    }
                }
            }
            if let name = network {
                HStack {
                    Text("Forget " + name + " on this Mac?")
                    Spacer()
                    Button("Cancel") { network = nil }
                    Button("Forget network", role: .destructive) {
                        network = nil
                        Task {
                            let interface = device
                            let result = await Task.detached {
                                CommandResult.run("/usr/sbin/networksetup", ["-removepreferredwirelessnetwork", interface, name])
                            }.value
                            note = result.text
                            loadNetworks()
                        }
                    }
                }
            }
            if !note.isEmpty { Text(note).font(.caption).foregroundStyle(OpsTheme.secondary) }
        }.modifier(GlassCard())
    }

    private func read(_ store: BrowserTraceStore) {
        do { rows = try TraceRows.query(store: store, search: search); note = "Showing up to 100 matches. Search to narrow the list." }
        catch { rows = []; note = error.localizedDescription }
    }

    private func loadNetworks() {
        Task {
            let result = await Task.detached {
                let ports = CommandResult.run("/usr/sbin/networksetup", ["-listallhardwareports"]).text.components(separatedBy: "\n\n")
                guard let port = ports.first(where: { $0.contains("Hardware Port: Wi-Fi\n") }),
                      let line = port.components(separatedBy: "\n").first(where: { $0.hasPrefix("Device: ") }) else {
                    return ("", [String](), "Wi-Fi interface unavailable.")
                }
                let device = String(line.dropFirst(8))
                let output = CommandResult.run("/usr/sbin/networksetup", ["-listpreferredwirelessnetworks", device])
                let lines = output.text.components(separatedBy: "\n").dropFirst()
                let names = lines.filter { $0.hasPrefix("\t") }.map { String($0.dropFirst()) }
                return (device, names, names.isEmpty ? output.text : "Select a saved network to forget it.")
            }.value
            (device, networks, note) = result
        }
    }
}

struct BrowserTraceStore: Identifiable {
    let url: URL
    let label: String
    let browser: String
    var id: URL { url }

    static func find(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [Self] {
        let fm = FileManager.default
        var items = [Self(url: home.appendingPathComponent("Library/Safari/History.db"), label: "Safari browsing history", browser: "com.apple.Safari")]
        let chrome = home.appendingPathComponent("Library/Application Support/Google/Chrome")
        for profile in (try? fm.contentsOfDirectory(at: chrome, includingPropertiesForKeys: nil)) ?? [] where profile.lastPathComponent == "Default" || profile.lastPathComponent.hasPrefix("Profile ") {
            for (path, title) in [("History", "browsing and download history"), ("Cookies", "cookies"), ("Network/Cookies", "network cookies")] {
                items.append(Self(url: profile.appendingPathComponent(path), label: "Chrome " + profile.lastPathComponent + " · " + title, browser: "com.google.Chrome"))
            }
        }
        return items.filter { fm.isReadableFile(atPath: $0.url.path) }
    }

    @MainActor func clear(exclusions: [String]) throws {
        guard !NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == browser }) else {
            throw NSError(domain: "Clenzy", code: 1, userInfo: [NSLocalizedDescriptionKey: "Quit the browser, then try again."])
        }
        let fm = FileManager.default
        guard Self.find().contains(where: { $0.url == url }) else { throw CocoaError(.fileNoSuchFile) }
        let files = ["-wal", "-shm", "-journal", ""].map { URL(fileURLWithPath: url.path + $0) }.filter { fm.fileExists(atPath: $0.path) }
        guard files.allSatisfy({ file in
            file.resolvingSymlinksInPath().path == file.path && !ScanContext.isExcluded(file.path, exclusions: exclusions) &&
            (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }) else { throw CocoaError(.fileWriteNoPermission) }
        var moved: [(URL, URL)] = []
        do {
            for file in files {
                var destination: NSURL?
                try fm.trashItem(at: file, resultingItemURL: &destination)
                if let destination = destination as URL? { moved.append((file, destination)) }
            }
        } catch {
            for (original, trashed) in moved.reversed() { try fm.moveItem(at: trashed, to: original) }
            throw error
        }
    }
}
