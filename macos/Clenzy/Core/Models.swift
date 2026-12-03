import Foundation

/// Risk shown in the preview. Only `.low` categories may run during login cleaning.
enum RiskLevel: String, Codable, Sendable, Equatable {
    case low
    case medium
    case high
}

enum CleanMode: String, Codable, Sendable, Equatable {
    /// A person pressed Clean.
    case manual
    /// Started because the user signed in. Never quits apps and never touches Trash, Xcode, or leftovers.
    case login
}

enum ModuleStatus: Equatable, Sendable {
    case ready
    case unsupported(String)
    case unavailable(String)
    case skipped(String)
}

struct ReviewedFile: Equatable, Sendable {
    let path: String
    let inode: UInt64
    let device: Int32
    let bytes: Int64
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int

    init?(_ path: String) {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        self.path = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        inode = info.st_ino
        device = info.st_dev
        bytes = info.st_size
        modifiedSeconds = info.st_mtimespec.tv_sec
        modifiedNanoseconds = info.st_mtimespec.tv_nsec
    }
}

struct ModuleEstimate: Equatable, Sendable, Identifiable {
    let id: String
    let title: String
    let status: ModuleStatus
    let fileCount: Int
    let byteCount: Int64
    /// A short sample for the details view. The cleaner re-walks the folder at delete time, so this list is not the deletion set.
    let samplePaths: [String]

    var recentBytes: Int64 = 0
    var sourcePath: String? = nil
    var reviewedFiles: [ReviewedFile] = []

    var isActionable: Bool {
        if case .ready = status { return fileCount > 0 || byteCount > 0 }
        return false
    }
}

struct ModuleCleanup: Equatable, Sendable {
    var deletedCount: Int
    var deletedBytes: Int64
    var skippedCount: Int
    var errors: [String]
    var status: ModuleStatus
}

struct SessionRecord: Codable, Equatable, Sendable, Identifiable {
    let id: UUID
    let startedAt: Date
    let finishedAt: Date
    let mode: String
    let dryRun: Bool
    let modules: [String]
    let discoveredCount: Int
    let discoveredBytes: Int64
    let deletedCount: Int
    let deletedBytes: Int64
    let skippedCount: Int
    let errors: [String]
    var removalBatch: RemovalBatch? = nil
    var observedFreeDelta: Int64? = nil
    var amountLabel: String {
        if removalBatch != nil { return dryRun ? "Would move to Trash" : "Moved to Trash" }
        return dryRun ? "Would remove" : "Removed"
    }
    let duration: TimeInterval
}

struct ScanContext: Sendable {
    var locations: Locations
    var now: Date
    var exclusions: [String]
    var dryRun: Bool
    var mode: CleanMode

    var removalBatch: RemovalBatch? = nil
    var reviewedFiles: [String: ReviewedFile]? = nil
    func permitsReviewedFile(_ url: URL, opened: stat) -> Bool {
        guard let reviewedFiles else { return true }
        let key = url.resolvingSymlinksInPath().standardizedFileURL.path
        guard let snapshot = reviewedFiles[key] else { return false }
        return snapshot.inode == opened.st_ino && snapshot.device == opened.st_dev
            && snapshot.bytes == opened.st_size && snapshot.modifiedSeconds == opened.st_mtimespec.tv_sec
            && snapshot.modifiedNanoseconds == opened.st_mtimespec.tv_nsec
    }

    func isExcluded(_ path: String) -> Bool {
        Self.isExcluded(path, exclusions: exclusions)
    }

    static func isExcluded(_ path: String, exclusions: [String]) -> Bool {
        guard !exclusions.isEmpty else { return false }
        let standard = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
        return exclusions.contains { exclusion in
            let root = URL(fileURLWithPath: exclusion).standardizedFileURL.resolvingSymlinksInPath().path
            return standard == root || standard.hasPrefix(root + "/")
        }
    }
}

struct Locations: Sendable, Equatable {
    var home: URL
    var temporaryDirectory: URL

    static func currentUser() -> Locations {
        Locations(
            home: FileManager.default.homeDirectoryForCurrentUser,
            temporaryDirectory: FileManager.default.temporaryDirectory
        )
    }

    func url(_ relativePath: String) -> URL {
        relativePath.split(separator: "/").reduce(home) { partial, component in
            partial.appendingPathComponent(String(component))
        }
    }
}

struct CleanRequest: Sendable {
    var mode: CleanMode
    var dryRun: Bool
    var categories: EnabledCategories
    var exclusions: [String]
    /// Manual runs may ask Safari or Chrome to quit. Login runs must leave this false.
    var allowBrowserQuit: Bool
    /// Manual Clean includes permanent Trash deletion; login cleaning never sets this.
    var emptyTrashConfirmed: Bool
    var includeThumbnails = true
    var removalBatch: RemovalBatch? = nil
    var reviewedFiles: [String: ReviewedFile]? = nil
    var selectedModuleIDs: Set<String>? = nil
}

struct EnabledCategories: Codable, Equatable, Sendable {
    var temporaryFiles: Bool = true
    var userCaches: Bool = true
    var diagnosticReports: Bool = true
    var chrome: Bool = true
    /// Kept so older settings still decode. The Mac app does not clean Edge.
    var edge: Bool = false
    var safari: Bool = true
    var emptyTrash: Bool = false
    var xcodeDerivedData: Bool = false
    var loginItemDiagnostics: Bool = true
    var leftoverScan: Bool = false
    var showMemory: Bool = true
    var showDisk: Bool = true

    /// Login cleaning is a subset: low risk, no Trash, no Xcode, no leftover removal.
    func forLogin() -> EnabledCategories {
        var copy = self
        copy.emptyTrash = false
        copy.xcodeDerivedData = false
        copy.leftoverScan = false
        return copy
    }
}

struct CleanRunResult: Equatable, Sendable {
    var modules: [ModuleCleanupReport]
    var record: SessionRecord

    var blockedModuleCount: Int {
        modules.filter { if case .unavailable = $0.cleanup.status { return true }; return false }.count
    }
    var incomplete: Bool {
        blockedModuleCount > 0 || !record.errors.isEmpty || modules.contains {
            if case .skipped = $0.cleanup.status { return true }
            return false
        }
    }
    var completionTitle: String {
        if record.dryRun { return blockedModuleCount > 0 ? "Preview incomplete · access needed" : "Dry run" }
        if !record.errors.isEmpty { return "Cleaning finished · review errors" }
        return blockedModuleCount > 0 ? "Cleaning finished · access needed" : "Cleaning complete"
    }
    var deletedBytes: Int64 { record.deletedBytes }
    var deletedCount: Int { record.deletedCount }
}

struct ModuleCleanupReport: Equatable, Sendable, Identifiable {
    var id: String { estimate.id }
    var estimate: ModuleEstimate
    var cleanup: ModuleCleanup
}

enum CleanEngineError: Error, Equatable {
    case alreadyRunning
}

enum ByteFormat {
    static func string(from bytes: Int64) -> String {
        let value = Double(max(0, bytes))
        let units = ["B", "KB", "MB", "GB", "TB"]
        var amount = value
        var unit = 0
        while amount >= 1024, unit < units.count - 1 {
            amount /= 1024
            unit += 1
        }
        if unit == 0 {
            return "\(Int(amount)) \(units[unit])"
        }
        return String(format: amount >= 10 ? "%.0f %@" : "%.1f %@", amount, units[unit])
    }
}
