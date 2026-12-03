import CryptoKit
import Foundation

struct KnownExecutableScan {
    struct Hit: Identifiable, Sendable {
        let url: URL
        let name: String
        let digest: Data
        var id: URL { url }
    }

    static func identities(_ data: Data) throws -> [Data: String] {
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        var rules: [Data: String] = [:]
        for rule in plist as? [[String: Any]] ?? [] {
            guard let name = rule["Description"] as? String,
                  let matches = rule["Matches"] as? [[String: Any]], matches.count == 1,
                  let match = matches.first, match["MatchType"] as? String == "Match",
                  let digest = match["Identity"] as? Data, digest.count == 20 else { continue }
            rules[digest] = name
        }
        return rules
    }

    static func digest(_ url: URL) -> Data? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        var hash = Insecure.SHA1()
        do {
            while let chunk = try file.read(upToCount: 1 << 20), !chunk.isEmpty { hash.update(data: chunk) }
            return Data(hash.finalize())
        } catch { return nil }
    }

    static func run(roots: [URL], rules: [Data: String]) -> (hits: [Hit], checked: Int, skipped: Int) {
        var hits: [Hit] = []
        var checked = 0
        var skipped = 0
        for root in roots {
            let files = DirectoryWalker.files(root: root, minimumAge: nil, exclusions: [], fileManager: .default)
            skipped += files.skippedCount + (files.accessDenied ? 1 : 0)
            for url in files.urls where FileManager.default.isExecutableFile(atPath: url.path) {
                guard let hash = digest(url) else { skipped += 1; continue }
                checked += 1
                if let name = rules[hash] { hits.append(Hit(url: url, name: name, digest: hash)) }
            }
        }
        return (hits, checked, skipped)
    }
}
