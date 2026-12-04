import Foundation

struct StoreUpdate: Identifiable, Sendable {
    let id: String
    let name: String
    let current: String
    let latest: String
    let store: URL

    private struct Lookup: Decodable {
        struct Entry: Decodable {
            let bundleId: String
            let version: String
            let trackId: Int
        }
        let results: [Entry]
    }

    static func check() async -> (items: [StoreUpdate], checked: Int, failed: Int) {
        let fm = FileManager.default
        var items: [StoreUpdate] = []
        var checked = 0
        var failed = 0
        var seen = Set<String>()
        let roots = [URL(fileURLWithPath: "/Applications"), fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        for root in roots {
            for url in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
                guard url.pathExtension == "app", let bundle = Bundle(url: url),
                      let id = bundle.bundleIdentifier, seen.insert(id).inserted,
                      let plist = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
                      let current = plist["CFBundleShortVersionString"] as? String else { continue }
                if bundle.appStoreReceiptURL.map({ fm.fileExists(atPath: $0.path) }) != true {
                    guard let raw = bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String,
                          let feed = URL(string: raw), feed.scheme == "https", feed.host != nil else { continue }
                    do {
                        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8))
                        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https",
                              let latest = VendorFeed.latest(data) else { failed += 1; continue }
                        checked += 1
                        if latest.compare(current, options: .numeric) == .orderedDescending {
                            items.append(Self(id: id, name: url.deletingPathExtension().lastPathComponent, current: current, latest: latest, store: url))
                        }
                    } catch { failed += 1 }
                    continue
                }
                var address = URLComponents(string: "https://itunes.apple.com/lookup")!
                address.queryItems = [URLQueryItem(name: "bundleId", value: id), URLQueryItem(name: "entity", value: "macSoftware")]
                guard let endpoint = address.url else { continue }
                do {
                    let (data, response) = try await URLSession.shared.data(for: URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12))
                    guard (response as? HTTPURLResponse)?.statusCode == 200,
                          let entry = try JSONDecoder().decode(Lookup.self, from: data).results.first(where: { $0.bundleId == id }) else { failed += 1; continue }
                    checked += 1
                    if entry.version.compare(current, options: .numeric) == .orderedDescending,
                       let store = URL(string: "macappstore://itunes.apple.com/app/id" + String(entry.trackId)) {
                        items.append(Self(id: id, name: url.deletingPathExtension().lastPathComponent, current: current, latest: entry.version, store: store))
                    }
                } catch { failed += 1 }
            }
        }
        return (items, checked, failed)
    }
}
