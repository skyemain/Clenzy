import Foundation
import ImageIO
import CoreGraphics

enum PhotoSimilarity {
    static func reviewGroups(_ findings: [StorageFinding]) -> [[StorageFinding]] {
        var order: [String] = []
        var groups: [String: [StorageFinding]] = [:]
        for finding in findings {
            guard let group = finding.group else { continue }
            if groups[group] == nil { order.append(group) }
            groups[group, default: []].append(finding)
        }
        return order.compactMap { key in
            guard let group = groups[key], group.count > 1 else { return nil }
            return group.sorted { first, second in
                let firstArea = Double(first.pixelWidth) * Double(first.pixelHeight)
                let secondArea = Double(second.pixelWidth) * Double(second.pixelHeight)
                if firstArea != secondArea { return firstArea > secondArea }
                if first.bytes != second.bytes { return first.bytes > second.bytes }
                return first.id < second.id
            }
        }
    }

    static func fingerprint(_ url: URL) -> UInt64? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 128
              ] as CFDictionary) else { return nil }
        var pixels = [UInt8](repeating: 0, count: 72)
        return pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: 9, height: 8,
                bitsPerComponent: 8, bytesPerRow: 9, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
            context.interpolationQuality = .high
            context.draw(thumbnail, in: CGRect(x: 0, y: 0, width: 9, height: 8))
            var result: UInt64 = 0
            for y in 0..<8 {
                for x in 0..<8 {
                    result <<= 1
                    if buffer[y * 9 + x] > buffer[y * 9 + x + 1] { result |= 1 }
                }
            }
            return result
        }
    }

    // With at most three differing bits, one of four 16-bit bands must match.
    static func clusters(_ hashes: [UInt64], strict: Bool = false) -> [[Int]] {
        var buckets: [Int: [Int]] = [:]
        var groups: [[Int]] = []
        for (index, hash) in hashes.enumerated() {
            let bands = (0..<4).map { ($0 << 16) | Int((hash >> ($0 * 16)) & 0xffff) }
            let candidates = Set(bands.flatMap { buckets[$0] ?? [] })
            if let match = candidates.sorted().first(where: {
                (hash ^ hashes[groups[$0][0]]).nonzeroBitCount <= (strict ? 1 : 3)
            }) {
                groups[match].append(index)
            } else {
                for band in bands { buckets[band, default: []].append(groups.count) }
                groups.append([index])
            }
        }
        return groups.filter { $0.count > 1 }
    }
}
