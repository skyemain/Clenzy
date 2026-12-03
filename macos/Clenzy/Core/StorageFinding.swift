import AppKit
import ImageIO
import CryptoKit
import UniformTypeIdentifiers

struct StorageFinding: Identifiable {
    let url: URL
    let bytes: Int64
    var id: String { url.path }
    var lastOpened: Date? = nil
    var modified: Date? = nil
    var duplicateHash: String? = nil
    var group: String? = nil
    var isFolder = false
    var canEvict = false
    var owner: String? = nil
    var pixelWidth = 0
    var pixelHeight = 0
    var lastOpenedText: String {
        guard let lastOpened else { return "Last opened unavailable" }
        return "Last opened " + lastOpened.formatted(date: .abbreviated, time: .omitted)
    }

    static func openedDate(_ url: URL) -> Date? {
        guard let metadata = MDItemCreateWithURL(nil, url as CFURL) else { return nil }
        return MDItemCopyAttribute(metadata, kMDItemLastUsedDate) as? Date
    }

    static func fileHash(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hash = SHA256()
        do {
            while let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty {
                hash.update(data: data)
            }
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        } catch { return nil }
    }

    static func supportURLs(for identifier: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        guard identifier.range(of: #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) != nil,
              !identifier.hasPrefix("com.apple."), identifier != Bundle.main.bundleIdentifier else { return [] }
        return ["Library/Caches/" + identifier, "Library/Application Support/" + identifier,
                "Library/Logs/" + identifier, "Library/HTTPStorages/" + identifier,
                "Library/Preferences/" + identifier + ".plist", "Library/Saved Application State/" + identifier + ".savedState"]
            .map { home.appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) && $0.resolvingSymlinksInPath().path == $0.path }
    }

    static let oneDriveCLI = "/Applications/OneDrive.app/Contents/MacOS/OneDrive"

    static func evictable(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isUbiquitousItemKey, .ubiquitousItemIsUploadedKey, .ubiquitousItemDownloadingStatusKey, .ubiquitousItemHasUnresolvedConflictsKey]) else { return false }
        return values.isRegularFile == true && values.isSymbolicLink != true && values.isUbiquitousItem == true && values.ubiquitousItemIsUploaded == true && values.ubiquitousItemHasUnresolvedConflicts == false && values.ubiquitousItemDownloadingStatus == .current
    }

    static func scan(_ name: String, strictPhotos: Bool = false, folder: URL? = nil, exclusions: [String] = [], home: URL = FileManager.default.homeDirectoryForCurrentUser) -> (items: [StorageFinding], message: String) {
        let fm = FileManager.default
        if name == "Cloud storage" {
            let root = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
            let result = DirectoryWalker.files(root: root, minimumAge: nil, exclusions: exclusions, fileManager: fm)
            let files = result.urls.filter(evictable).map { url in
                StorageFinding(url: url, bytes: Int64((try? url.resourceValues(forKeys: [.fileAllocatedSizeKey]).fileAllocatedSize) ?? 0), lastOpened: openedDate(url), canEvict: true)
            }
            let providers = home.appendingPathComponent("Library/CloudStorage")
            var others: [StorageFinding] = []
            for provider in (try? fm.contentsOfDirectory(at: providers, includingPropertiesForKeys: nil)) ?? [] {
                if provider.lastPathComponent.hasPrefix("OneDrive"), fm.isExecutableFile(atPath: Self.oneDriveCLI) {
                    for file in DirectoryWalker.files(root: provider, minimumAge: nil, exclusions: exclusions, fileManager: fm).urls {
                        let bytes = (try? file.resourceValues(forKeys: [.fileAllocatedSizeKey]).fileAllocatedSize) ?? 0
                        if bytes > 0 { others.append(StorageFinding(url: file, bytes: Int64(bytes), group: "OneDrive download", canEvict: true)) }
                    }
                } else if provider.lastPathComponent.hasPrefix("Dropbox") || provider.lastPathComponent.hasPrefix("GoogleDrive") {
                    let label = provider.lastPathComponent.hasPrefix("Dropbox") ? "Dropbox · Make online-only in Finder" : "Google Drive · Manage offline access in Finder"
                    for file in DirectoryWalker.files(root: provider, minimumAge: nil, exclusions: exclusions, fileManager: fm).urls {
                        let bytes = (try? file.resourceValues(forKeys: [.fileAllocatedSizeKey]).fileAllocatedSize) ?? 0
                        if bytes > 0 { others.append(StorageFinding(url: file, bytes: Int64(bytes), group: label)) }
                    }
                } else {
                    others.append(StorageFinding(url: provider, bytes: DirectoryWalker.collect(root: provider, minimumAge: nil, exclusions: exclusions, fileManager: fm).byteCount, group: "Provider-managed folder"))
                }
            }
            return ((files + others).sorted { $0.bytes > $1.bytes }, "Review local downloads. iCloud Drive and OneDrive support online-only files here.")
        }
        if name == "Privacy" {
            let paths = ["Library/Caches/com.apple.Safari", "Library/Caches/Google/Chrome", "Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments"]
            var entries: [StorageFinding] = []
            for path in paths {
                let root = home.appendingPathComponent(path)
                let files = DirectoryWalker.files(root: root, minimumAge: nil, exclusions: exclusions, fileManager: fm)
                for url in files.urls {
                    guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { continue }
                    entries.append(StorageFinding(url: url, bytes: Int64(values.fileSize ?? 0), lastOpened: openedDate(url), modified: values.contentModificationDate, group: path.contains("RecentDocuments") ? "Recent documents list" : "Browser cache"))
                }
            }
            return (entries.sorted { $0.bytes > $1.bytes }, "Select browser cache files and recent-document lists to clear. Quit the browser before clearing its cache.")
        }
        if name == "Developer storage" {
            let roots = [(".ollama/models", "Ollama models"), (".cache/huggingface/hub", "Hugging Face models"),
                         (".codex/sessions", "Codex sessions"), (".codex/worktrees", "Codex worktrees"),
                         (".lmstudio/models", "LM Studio models")]
            let items = roots.compactMap { path, label -> StorageFinding? in
                let url = home.appendingPathComponent(path)
                guard fm.fileExists(atPath: url.path), !ScanContext.isExcluded(url.path, exclusions: exclusions),
                      url.resolvingSymlinksInPath().path == url.path else { return nil }
                let stats = DirectoryWalker.collect(root: url, minimumAge: nil, exclusions: exclusions, fileManager: fm, includeHidden: true)
                return StorageFinding(url: url, bytes: stats.byteCount, group: label, isFolder: true)
            }
            return (items.sorted { $0.bytes > $1.bytes }, "Local models, sessions and worktrees")
        }
        if name == "Storage map" {
            let urls = folder.map { (try? fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [] } ?? ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Library"].map { home.appendingPathComponent($0) }
            var incomplete = false
            let items = urls.compactMap { url -> StorageFinding? in
                guard !ScanContext.isExcluded(url.path, exclusions: exclusions),
                      let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]), values.isSymbolicLink != true else { return nil }
                if values.isDirectory != true {
                    return StorageFinding(url: url, bytes: Int64(values.fileSize ?? 0), lastOpened: openedDate(url))
                }
                let result = DirectoryWalker.collect(root: url, minimumAge: nil, exclusions: exclusions, fileManager: fm, includeHidden: true)
                incomplete = incomplete || result.accessDenied || result.skippedCount > 0
                return StorageFinding(url: url, bytes: result.byteCount, isFolder: true)
            }.sorted { $0.bytes > $1.bytes }
            return (items, incomplete ? "Accessible files measured. Some items were skipped or inaccessible." : "Measured accessible files in your home folders.")
        }
        if name == "Startup items" {
            let roots = [home.appendingPathComponent("Library/LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchDaemons")]
            let entries = roots.flatMap { (try? fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
            return (entries.filter { $0.pathExtension == "plist" }.map { StorageFinding(url: $0, bytes: Int64((try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)) }, "Launch configurations in user and shared Library folders.")
        }
        if name == "Extensions" {
            let roots = ["Library/QuickLook", "Library/Spotlight", "Library/Internet Plug-Ins"]
                .map { home.appendingPathComponent($0) } + [
                    URL(fileURLWithPath: "/Library/QuickLook"),
                    URL(fileURLWithPath: "/Library/Spotlight"),
                    URL(fileURLWithPath: "/Library/Internet Plug-Ins")
                ]
            var extensions: [StorageFinding] = []
            for root in roots {
                let entries = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                for url in entries {
                    let stats = DirectoryWalker.collect(root: url, minimumAge: nil, exclusions: exclusions, fileManager: fm, includeHidden: true)
                    let bytes = stats.byteCount > 0 ? stats.byteCount : Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                    extensions.append(StorageFinding(url: url, bytes: bytes, lastOpened: openedDate(url)))
                }
            }
            for apps in [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")] {
                for app in (try? fm.contentsOfDirectory(at: apps, includingPropertiesForKeys: nil)) ?? [] where app.pathExtension == "app" {
                    let plugins = app.appendingPathComponent("Contents/PlugIns")
                    for url in (try? fm.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil)) ?? [] where url.pathExtension == "appex" {
                        let info = Bundle(url: url)?.infoDictionary?["NSExtension"] as? [String: Any]
                        guard let point = info?["NSExtensionPointIdentifier"] as? String, point.hasPrefix("com.apple.Safari.") else { continue }
                        let bytes = DirectoryWalker.collect(root: url, minimumAge: nil, exclusions: exclusions, fileManager: fm).byteCount
                        extensions.append(StorageFinding(url: url, bytes: bytes, group: "Safari · " + app.deletingPathExtension().lastPathComponent))
                    }
                }
            }
            for browser in ["Google/Chrome", "Microsoft Edge", "BraveSoftware/Brave-Browser"] {
                let base = home.appendingPathComponent("Library/Application Support/" + browser)
                for profile in (try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? [] {
                    let root = profile.appendingPathComponent("Extensions")
                    for url in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [] {
                        let stats = DirectoryWalker.collect(root: url, minimumAge: nil, exclusions: exclusions, fileManager: fm)
                        extensions.append(StorageFinding(url: url, bytes: stats.byteCount, lastOpened: openedDate(url), group: browser + " · " + profile.lastPathComponent))
                    }
                }
            }
            return (extensions.sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }, "Chromium browser extensions, Quick Look, Spotlight and Internet plug-ins.")
        }
        if name == "System data" {
            let library = home.appendingPathComponent("Library")
            let names = ((try? fm.contentsOfDirectory(at: library, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []).filter {
                guard let v = try? $0.resourceValues(forKeys: [.isDirectoryKey,.isSymbolicLinkKey]) else { return false }
                return v.isDirectory == true && v.isSymbolicLink != true && !ScanContext.isExcluded($0.path, exclusions: exclusions)
            }.map(\.lastPathComponent)
            var incomplete = false
            let entries = names.map { name in
                let url = library.appendingPathComponent(name)
                let stats = DirectoryWalker.collect(root: url, minimumAge: nil, exclusions: exclusions, fileManager: fm, includeHidden: true)
                incomplete = incomplete || stats.accessDenied || stats.skippedCount > 0
                return StorageFinding(url: url, bytes: stats.byteCount, isFolder: true)
            }.sorted { $0.bytes > $1.bytes }
            return (entries, incomplete ? "Accessible files measured. Some items were skipped or inaccessible." : "Measured accessible files in your Library.")
        }
        if name == "App leftovers" {
            let support = home.appendingPathComponent("Library/Application Support")
            let urls = (try? fm.contentsOfDirectory(at: support, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            let entries = urls.filter { url in
                let id = url.lastPathComponent
                return id.contains(".") && !id.hasPrefix("com.apple.") && NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) == nil && !ScanContext.isExcluded(url.path, exclusions: exclusions)
            }.map { url in
                StorageFinding(url: url, bytes: DirectoryWalker.collect(root: url, minimumAge: nil, exclusions: exclusions, fileManager: fm).byteCount, group: "No registered app with this identifier")
            }
            let roots = [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
            var names = Set<String>()
            for root in roots {
                for app in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] where app.pathExtension == "app" {
                    names.insert(app.deletingPathExtension().lastPathComponent.lowercased())
                    if let vendor = Bundle(url: app)?.bundleIdentifier?.split(separator: ".").dropFirst().first, vendor.count >= 3 {
                        names.insert(vendor.lowercased())
                    }
                }
            }
            let candidates = urls.filter { !$0.lastPathComponent.contains(".") && !ScanContext.isExcluded($0.path, exclusions: exclusions) }
            let named = candidates.map { url in
                let known = names.contains(url.lastPathComponent.lowercased())
                return StorageFinding(url: url, bytes: DirectoryWalker.collect(root: url, minimumAge: nil, exclusions: exclusions, fileManager: fm).byteCount, group: known ? "App or vendor name match · may be shared" : "Unmatched support folder · ownership unknown")
            }
            return ((entries + named).sorted { $0.bytes > $1.bytes }, "Review support folders by identifier, app or vendor name. Shared folders and helpers may still be in use.")

        }
        if name == "App uninstaller" {
            let roots = [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
            var apps: [StorageFinding] = []
            for root in roots {
                let entries = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                for url in entries where url.pathExtension == "app" {
                    let indexedSize = MDItemCreateWithURL(nil, url as CFURL).flatMap { MDItemCopyAttribute($0, kMDItemFSSize) as? NSNumber }?.int64Value
                    let size = indexedSize ?? DirectoryWalker.collect(root: url, minimumAge: nil, exclusions: exclusions, fileManager: fm, includeHidden: true).byteCount
                    apps.append(StorageFinding(url: url, bytes: size, lastOpened: openedDate(url), group: "Application"))
                    if let identifier = Bundle(url: url)?.bundleIdentifier {
                        for support in supportURLs(for: identifier, home: home) where !apps.contains(where: { $0.url == support }) {
                            let stats = DirectoryWalker.collect(root: support, minimumAge: nil, exclusions: exclusions, fileManager: fm, includeHidden: true)
                            let size = max(stats.byteCount, Int64((try? support.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
                            apps.append(StorageFinding(url: support, bytes: size, lastOpened: openedDate(support), group: url.lastPathComponent + " · associated data", owner: identifier))
                        }
                    }
                }
            }
            apps.sort { $0.bytes > $1.bytes }
            return (apps, "Select an app and any associated data separately. Quit the app before moving it to Trash.")
        }
        let roots = ["Downloads", "Desktop", "Documents", "Movies", "Pictures"].map { home.appendingPathComponent($0) }
        var items: [StorageFinding] = []
        var incomplete = false
        if name == "Photos & videos" {
            for root in roots {
                let files = DirectoryWalker.files(root: root, minimumAge: nil, exclusions: exclusions, fileManager: fm, skipPackages: true)
                for url in files.urls {
                    guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) || type.conforms(to: .movie),
                          let v = try? url.resourceValues(forKeys: [.fileSizeKey,.contentModificationDateKey]) else { continue }
                    var category = type.conforms(to: .movie) ? "Video" : "Photo"
                    if category == "Photo", let metadata = MDItemCreateWithURL(nil, url as CFURL),
                       MDItemCopyAttribute(metadata, "kMDItemIsScreenCapture" as CFString) as? Bool == true,
                       let date = v.contentModificationDate, Date().timeIntervalSince(date) >= 90 * 86400 {
                        category = "Old screenshot"
                    }
                    items.append(StorageFinding(url: url, bytes: Int64(v.fileSize ?? 0), lastOpened: openedDate(url), modified: v.contentModificationDate, group: category))
                }
            }
            return (items.sorted { $0.bytes > $1.bytes }, "Loose photos and videos in personal folders, including small files and unique images.")
        }
        if name == "Similar photos" {
            let photoExclusions = exclusions + [home.appendingPathComponent("Movies/CapCut/User Data/Cache").path]
            var hashes: [UInt64] = []
            for root in roots {
                let result = DirectoryWalker.files(root: root, minimumAge: nil, exclusions: photoExclusions, fileManager: fm, skipPackages: true)
                for url in result.urls where ["jpg","jpeg","png","tiff","tif","heic","webp"].contains(url.pathExtension.lowercased()) {
                    guard let hash = autoreleasepool(invoking: { PhotoSimilarity.fingerprint(url) }),
                          let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { continue }
                    let properties = CGImageSourceCreateWithURL(url as CFURL, nil).flatMap {
                        CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any]
                    }
                    hashes.append(hash)
                    items.append(StorageFinding(url: url, bytes: Int64(values.fileSize ?? 0), lastOpened: openedDate(url), modified: values.contentModificationDate, pixelWidth: properties?[kCGImagePropertyPixelWidth] as? Int ?? 0, pixelHeight: properties?[kCGImagePropertyPixelHeight] as? Int ?? 0))
                }
            }
            let matches = PhotoSimilarity.clusters(hashes, strict: strictPhotos).enumerated().flatMap { group, indices in
                indices.map { index in
                    var item = items[index]
                    item.group = "Photo group " + String(group + 1)
                    return item
                }
            }
            return (matches, "Grouped visually related images in personal folders. Review each match before removing it.")
        }
        if name == "Duplicates" {
            var sizes: [Int64: [URL]] = [:]
            for root in roots {
                let result = DirectoryWalker.files(root: root, minimumAge: nil, exclusions: exclusions, fileManager: fm, skipPackages: true)
                incomplete = incomplete || result.accessDenied || result.skippedCount > 0
                for url in result.urls {
                    let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                    if size > 0 { sizes[size, default: []].append(url) }
                }
            }
            for (size, urls) in sizes where urls.count > 1 {
                for url in urls {
                    guard let digest = fileHash(url),
                          let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                          Int64(values.fileSize ?? -1) == size else { incomplete = true; continue }
                    items.append(StorageFinding(url: url, bytes: size, lastOpened: openedDate(url), modified: values.contentModificationDate, duplicateHash: digest))
                }
            }
            let groups = Dictionary(grouping: items, by: { $0.duplicateHash! })
            items = groups.values.filter { $0.count > 1 }.sorted { ($0.first?.bytes ?? 0) > ($1.first?.bytes ?? 0) }.enumerated().flatMap { index, group in
                group.map { finding in
                    var labeled = finding
                    labeled.group = "Identical group " + String(index + 1)
                    return labeled
                }
            }
            return (items, incomplete ? "Exact matches from accessible files. Some files were skipped or could not be read." : "Exact matches in Downloads, Desktop, Documents, Movies and Pictures. Keep at least one copy.")
        }
        for root in roots {
            let result = DirectoryWalker.files(root: root, minimumAge: nil, exclusions: exclusions, fileManager: fm, skipPackages: true)
            incomplete = incomplete || result.accessDenied || result.skippedCount > 0
            for url in result.urls {
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                let size = Int64(values?.fileSize ?? 0)
                let opened = openedDate(url)
                let old = (opened ?? values?.contentModificationDate).map { $0 < Date().addingTimeInterval(-365 * 86400) } ?? false
                if size >= 100_000_000 || (old && size >= 1_000_000) { items.append(StorageFinding(url: url, bytes: size, lastOpened: openedDate(url), modified: values?.contentModificationDate)) }
            }
        }
        return (items.sorted { $0.bytes > $1.bytes }, incomplete ? "Files over 100 MB and files over 1 MB last opened or modified more than a year ago. Some items were skipped or inaccessible." : "Files over 100 MB and files over 1 MB last opened or modified more than a year ago.")
    }

}
