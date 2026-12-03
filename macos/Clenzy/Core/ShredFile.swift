import Darwin
import Foundation

/// Keep the reviewed inode open while overwriting. Refuse shared hard links.
struct ShredFile: Identifiable, Sendable {
    let url: URL
    let device: dev_t
    let inode: ino_t
    let size: off_t
    let modified: timespec
    var id: URL { url }

    init?(_ url: URL) {
        var info = stat()
        guard url.isFileURL, !ProtectedPaths.isReserved(url),
              url.standardizedFileURL.path == url.resolvingSymlinksInPath().standardizedFileURL.path,
              lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_nlink == 1 else { return nil }
        self.url = url
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        modified = info.st_mtimespec
    }

    func erase() -> Bool {
        let fd = open(url.path, O_WRONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, matches(info),
              info.st_size == size, info.st_mtimespec.tv_sec == modified.tv_sec,
              info.st_mtimespec.tv_nsec == modified.tv_nsec else { return false }
        let zeros = Data(repeating: 0, count: 65536)
        var remaining = size
        while remaining > 0 {
            let count = min(Int(remaining), zeros.count)
            let written = zeros.withUnsafeBytes { write(fd, $0.baseAddress, count) }
            guard written > 0 else { return false }
            remaining -= off_t(written)
        }
        guard fsync(fd) == 0, lstat(url.path, &info) == 0, matches(info), info.st_size == size else { return false }
        return unlink(url.path) == 0
    }

    private func matches(_ info: stat) -> Bool {
        info.st_dev == device && info.st_ino == inode && info.st_nlink == 1 && info.st_mode & S_IFMT == S_IFREG
    }
}
