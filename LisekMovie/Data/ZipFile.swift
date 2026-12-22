import Foundation
#if canImport(Compression)
import Compression
#endif

/// Reads files out of a ZIP archive (an EPUB): only what a book needs, with limits, since
/// the archive comes from somebody else.
final class ZipFile {
    struct Entry {
        var method: UInt16
        var packed: Int
        var size: Int
        /// Where the entry's own header is.
        var offset: Int
    }

    private static let maxEntries = 20_000
    private static let maxSize = 64 * 1024 * 1024

    private let data: Data
    private(set) var entries: [String: Entry] = [:]

    init?(_ archive: Data) {
        data = archive
        guard let end = Self.findEnd(archive) else { return nil }
        let count = Self.int16(archive, end + 10)
        var at = Self.int32(archive, end + 16)
        guard count <= Self.maxEntries else { return nil }
        for _ in 0..<count {
            guard at + 46 <= archive.count, Self.int32(archive, at) == 0x0201_4b50 else { break }
            let name = Self.int16(archive, at + 28)
            let extra = Self.int16(archive, at + 30), comment = Self.int16(archive, at + 32)
            guard at + 46 + name <= archive.count else { break }
            let path = String(decoding: Self.slice(archive, at + 46, name), as: UTF8.self)
            entries[path] = Entry(
                method: UInt16(Self.int16(archive, at + 10)),
                packed: Self.int32(archive, at + 20),
                size: Self.int32(archive, at + 24),
                offset: Self.int32(archive, at + 42)
            )
            at += 46 + name + extra + comment
        }
        guard !entries.isEmpty else { return nil }
    }

    /// The contents of the file `path`; nil when it is missing, damaged or too large.
    func read(_ path: String) -> Data? {
        guard let entry = entries[path], entry.size <= Self.maxSize, entry.offset + 30 <= data.count,
              Self.int32(data, entry.offset) == 0x0403_4b50 else { return nil }
        let start = entry.offset + 30 + Self.int16(data, entry.offset + 26) + Self.int16(data, entry.offset + 28)
        guard start + entry.packed <= data.count else { return nil }
        let packed = Self.slice(data, start, entry.packed)
        switch entry.method {
        case 0: return packed
        case 8: return Self.inflate(packed, size: entry.size)
        default: return nil
        }
    }

    private static func inflate(_ packed: Data, size: Int) -> Data? {
        guard size > 0 else { return Data() }
        #if canImport(Compression)
        var out = Data(count: size)
        let written = out.withUnsafeMutableBytes { to in
            packed.withUnsafeBytes { from -> Int in
                guard let to = to.bindMemory(to: UInt8.self).baseAddress, let from = from.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(to, size, from, packed.count, nil, COMPRESSION_ZLIB)
            }
        }
        return written == size ? out : nil
        #else
        return nil
        #endif
    }

    /// The directory's end record: near the end, before a comment of at most 64 KB.
    private static func findEnd(_ data: Data) -> Int? {
        var at = data.count - 22
        let last = max(at - 65_535, 0)
        while at >= last, at >= 0 {
            if int32(data, at) == 0x0605_4b50 { return at }
            at -= 1
        }
        return nil
    }

    private static func slice(_ data: Data, _ at: Int, _ count: Int) -> Data {
        data.subdata(in: data.startIndex + at..<data.startIndex + at + count)
    }

    private static func int16(_ data: Data, _ at: Int) -> Int {
        let i = data.startIndex + at
        return Int(data[i]) | Int(data[i + 1]) << 8
    }

    private static func int32(_ data: Data, _ at: Int) -> Int { int16(data, at) | int16(data, at + 2) << 16 }
}
