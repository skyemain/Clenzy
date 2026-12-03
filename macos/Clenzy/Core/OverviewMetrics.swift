import Foundation
import UniformTypeIdentifiers

enum OverviewMetrics {
    static func segments(_ name: String, _ items: [StorageFinding]) -> [Double] {
        let values: [Int64]
        switch name {
        case "Duplicates":
            values = Dictionary(grouping: items, by: \.duplicateHash).values.map { ($0.first?.bytes ?? 0) * Int64(max(0, $0.count - 1)) }
        case "Large files":
            values = Dictionary(grouping: items, by: mediaKind).values.map { $0.reduce(0) { $0 + $1.bytes } }
        case "App uninstaller": values = items.filter { $0.group == "Application" }.map(\.bytes)
        default: values = items.map(\.bytes)
        }
        let sorted = values.filter { $0 > 0 }.sorted(by: >)
        let total = sorted.reduce(0.0) { $0 + Double($1) }
        guard total > 0 else { return [] }
        return (Array(sorted.prefix(3)) + [sorted.dropFirst(3).reduce(0,+)]).map { Double($0) / total }
    }

    private static func mediaKind(_ item: StorageFinding) -> String {
        let type = UTType(filenameExtension: item.url.pathExtension)
        if type?.conforms(to: .movie) == true { return "Videos" }
        if type?.conforms(to: .image) == true { return "Images" }
        if type?.conforms(to: .audio) == true { return "Audio" }
        return "Other files"
    }
    static func summary(_ tool: String, _ items: [StorageFinding], now: Date = Date()) -> String {
        let size = ByteFormat.string(from:)
        let ranked = items.sorted { $0.bytes > $1.bytes }
        func lines(_ rows: [StorageFinding]) -> String {
            rows.prefix(3).map { $0.url.lastPathComponent + " · " + size($0.bytes) }.joined(separator: "\n")
        }
        switch tool {
        case "App uninstaller":
            let apps = ranked.filter { $0.group == "Application" }
            let unused = apps.filter { $0.lastOpened.map { now.timeIntervalSince($0) > 90 * 86400 } == true }
            return "\(apps.count) apps · \(unused.count) last opened over 90 days ago (\(size(unused.reduce(0) { $0 + $1.bytes })))\n" + lines(apps)
        case "Duplicates":
            let groups = Dictionary(grouping: items, by: \.duplicateHash)
            let reclaimable = groups.values.compactMap { group -> (String, Int64)? in
                guard let first = group.first else { return nil }
                return (first.url.lastPathComponent, first.bytes * Int64(group.count - 1))
            }.sorted { $0.1 > $1.1 }
            return size(reclaimable.reduce(0) { $0 + $1.1 }) + " in extra copies\n" + reclaimable.prefix(3).map { $0.0 + " · " + size($0.1) }.joined(separator: "\n")
        case "Large files":
            let groups = Dictionary(grouping: items, by: mediaKind)
            return "\(items.count) large or old files\n" + groups.map { ($0.key, $0.value.reduce(Int64(0)) { $0 + $1.bytes }) }.sorted { $0.1 > $1.1 }.map { $0.0 + " · " + size($0.1) }.joined(separator: "\n")
        case "Storage map": return "Largest measured home folders\n" + lines(ranked)
        case "System data": return size(items.reduce(0) { $0 + $1.bytes }) + " measured\n" + lines(ranked)
        default: return "\(items.count) items · " + size(items.reduce(0) { $0 + $1.bytes })
        }
    }

    static func startup(_ items: [StorageFinding]) -> String {
        let jobs = CommandResult.run("/bin/launchctl", ["list"])
        guard jobs.status == 0 else { return "Startup state unavailable" }
        let active = Set(jobs.text.split(separator: "\n").compactMap { line -> String? in
            let cols = line.split(separator: "\t")
            guard cols.count == 3, Int(cols[0]) != nil else { return nil }
            return String(cols[2])
        })
        var running = 0, idle = 0, unknown = 0
        for item in items {
            guard !item.id.contains("/LaunchDaemons/"), let data = try? Data(contentsOf: item.url),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let label = plist["Label"] as? String else { unknown += 1; continue }
            if active.contains(label) { running += 1 } else { idle += 1 }
        }
        return "\(running) running · \(idle) inactive · \(unknown) unverified"
    }
}
