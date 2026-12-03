import SwiftUI

struct ShredChooser: View {
    @Binding var selection: [ShredFile]
    let exclusions: [String]
    @State private var folder: URL?
    @State private var rows: [URL] = []
    @State private var status = ""
    @State private var token = UUID()
    private let home = FileManager.default.homeDirectoryForCurrentUser

    nonisolated static func suggested(_ url: URL) -> Bool {
        let name = url.deletingPathExtension().lastPathComponent.lowercased()
        if ["pem", "p12", "pfx", "key"].contains(url.pathExtension.lowercased()) { return true }
        return ["pdf","jpg","jpeg","png","doc","docx","xlsx","txt"].contains(url.pathExtension.lowercased()) &&
            ["statement","contract","passport","license","licence","tax return","identity","ssn"].contains(where: name.contains)
    }

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Button("Find files") { load(nil) }
                Button("Choose files") { load(home) }
                if let folder, folder.path != "/" {
                    Button("Up one folder") { load(folder.deletingLastPathComponent()) }
                }
            }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(OpsTheme.secondary) }
            if !rows.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading) {
                        ForEach(rows, id: \.self) { url in
                            HStack {
                                Text(url.lastPathComponent).lineLimit(1).help(url.path)
                                Spacer()
                                if url.hasDirectoryPath {
                                    Button("Open") { load(url) }
                                } else {
                                    Button(selection.contains { $0.url == url } ? "Added" : "Add") {
                                        if let file = ShredFile(url) { selection.append(file) }
                                    }.disabled(selection.contains { $0.url == url })
                                }
                            }
                        }
                    }
                }.frame(height: 170)
            }
        }
    }

    private func load(_ directory: URL?) {
        let request = UUID()
        token = request
        folder = directory
        rows = []
        status = "Looking for files…"
        let exclude = exclusions
        let base = home
        Task {
            do {
                let found = try await Task.detached(priority: .utility) {
                    if let directory {
                        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]).filter {
                            !ScanContext.isExcluded($0.path, exclusions: exclude) && ($0.hasDirectoryPath || ShredFile($0) != nil)
                        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                    }
                    return ["Downloads","Desktop","Documents"].flatMap {
                        DirectoryWalker.files(root: base.appendingPathComponent($0), minimumAge: nil, exclusions: exclude, fileManager: .default, skipPackages: true).urls
                    }.filter { Self.suggested($0) && ShredFile($0) != nil }
                }.value
                guard request == token else { return }
                rows = found
                status = directory?.path ?? "\(found.count) filename matches · Choose files to add for review."
            } catch { if request == token { status = error.localizedDescription } }
        }
    }
}
