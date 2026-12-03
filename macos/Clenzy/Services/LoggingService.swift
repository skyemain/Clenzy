import Foundation
import OSLog

enum AppLog {
    static let clean = Logger(subsystem: "com.skyemain.CleanSlate", category: "clean")

    static func finished(_ record: SessionRecord) {
        clean.info("Clean finished mode=\(record.mode, privacy: .public) deleted=\(record.deletedCount, privacy: .public) bytes=\(record.deletedBytes, privacy: .public) errors=\(record.errors.count, privacy: .public)")
    }
}

struct HistoryStore: Sendable {
    var fileURL: URL
    var limit: Int = 50

    static func applicationSupport() -> HistoryStore {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Clenzy", isDirectory: true)
        return HistoryStore(fileURL: root.appendingPathComponent("history.json"))
    }

    func load() -> [SessionRecord] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([SessionRecord].self, from: data)) ?? []
    }

    func append(_ record: SessionRecord) throws {
        var records = load()
        records.append(record)
        if records.count > limit {
            records = Array(records.suffix(limit))
        }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(records).write(to: fileURL, options: .atomic)
    }

    func clear() throws {
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
    }

    static func report(from records: [SessionRecord]) -> String {
        if records.isEmpty { return "Clenzy has no cleaning history yet.\n" }
        return records.reversed().map { record in
            let when = ISO8601DateFormatter().string(from: record.finishedAt)
            let verb = record.amountLabel
            return """
            \(when)  \(record.mode)
            \(verb): \(ByteFormat.string(from: record.deletedBytes))
            Files cleaned: \(record.deletedCount)
            Files skipped: \(record.skippedCount)
            Errors: \(record.errors.count)
            Duration: \(String(format: "%.1f", record.duration)) seconds
            """
        }.joined(separator: "\n\n")
    }
}


struct RemovalBatch: Codable, Equatable, Sendable {
    var id = UUID()
    var date = Date()
    let title: String
}

struct TrashRecord: Codable, Sendable {
    let original: URL
    let trashed: URL
    var id: UUID?
    var batch: RemovalBatch?
    var inode: UInt64?
    var device: Int32?
}

struct RemovalHistory {
    let directory: URL
    static let shared = RemovalHistory(directory: HistoryStore.applicationSupport().fileURL.deletingLastPathComponent())
    private var entries: URL { directory.appendingPathComponent("Removed") }
    private var legacy: URL { directory.appendingPathComponent("trash-history.json") }

    func load() throws -> [TrashRecord] {
        let fm = FileManager.default
        var records: [TrashRecord] = []
        if fm.fileExists(atPath: legacy.path) {
            records = try JSONDecoder().decode([TrashRecord].self, from: Data(contentsOf: legacy))
        }
        if fm.fileExists(atPath: entries.path) {
            for url in try fm.contentsOfDirectory(at: entries, includingPropertiesForKeys: nil) where url.pathExtension == "json" {
                records.append(try JSONDecoder().decode(TrashRecord.self, from: Data(contentsOf: url)))
            }
        }
        return records.sorted { ($0.batch?.date ?? .distantPast) > ($1.batch?.date ?? .distantPast) }
    }

    @discardableResult func move(_ original: URL, batch: RemovalBatch) throws -> TrashRecord {
        let fm = FileManager.default
        try fm.createDirectory(at: entries, withIntermediateDirectories: true)
        var destination: NSURL?
        try fm.trashItem(at: original, resultingItemURL: &destination)
        guard let trashed = destination as URL? else { throw CocoaError(.fileNoSuchFile) }
        let id = UUID()
        var info = stat()
        let identified = lstat(trashed.path, &info) == 0
        let record = TrashRecord(original: original, trashed: trashed, id: id, batch: batch,
                                 inode: identified ? info.st_ino : nil, device: identified ? info.st_dev : nil)
        do {
            try JSONEncoder().encode(record).write(to: entries.appendingPathComponent(id.uuidString + ".json"), options: .atomic)
        } catch {
            try fm.moveItem(at: trashed, to: original)
            throw error
        }
        return record
    }

    func restore(_ record: TrashRecord) throws {
        let fm = FileManager.default
        let parent = record.original.deletingLastPathComponent()
        guard parent.standardizedFileURL.path == parent.resolvingSymlinksInPath().standardizedFileURL.path,
              !fm.fileExists(atPath: record.original.path) else { throw CocoaError(.fileWriteFileExists) }
        var current = stat()
        guard lstat(record.trashed.path, &current) == 0,
              record.inode == nil || (record.inode == current.st_ino && record.device == current.st_dev) else { throw CocoaError(.fileNoSuchFile) }
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        try fm.moveItem(at: record.trashed, to: record.original)
        if let id = record.id {
            try fm.removeItem(at: entries.appendingPathComponent(id.uuidString + ".json"))
        } else {
            let old = try JSONDecoder().decode([TrashRecord].self, from: Data(contentsOf: legacy))
            try JSONEncoder().encode(old.filter { $0.trashed != record.trashed }).write(to: legacy, options: .atomic)
        }
    }
}
