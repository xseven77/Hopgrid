import CoreFoundation
import Foundation

/// High-performance ~61 KB O(1) lookup table for all 20,902 standard CJK Unified Ideographs (U+4E00...U+9FA5).
/// Persisted to ~/Library/Caches/Hopgrid/pinyin-v1.bin so subsequent launches warm up in < 0.5 ms.
public final class PinyinTable: @unchecked Sendable {
    public static let shared = PinyinTable()

    static let cjkStart: Int = 0x4E00
    static let cjkEnd: Int = 0x9FA5
    static let cjkCount: Int = cjkEnd - cjkStart + 1

    private let lock = NSLock()
    private var isLoaded = false
    private var syllablePool: [String] = [""]
    private var cjkPinyinID = [UInt16](repeating: 0, count: cjkCount)
    private var cjkInitial = [UInt8](repeating: 0, count: cjkCount)

    private static var cacheFileURL: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches
            .appendingPathComponent(HopgridStrings.appName, isDirectory: true)
            .appendingPathComponent("pinyin-v1.bin")
    }

    private init() {}

    func ensureLoaded() {
        lock.lock()
        defer { lock.unlock() }
        if isLoaded { return }
        if loadFromDisk() {
            isLoaded = true
            return
        }
        buildTable()
        saveToDisk()
        isLoaded = true
    }

    @inline(__always)
    static func charBit(_ byte: UInt8) -> UInt64 {
        if byte >= 97 && byte <= 122 { // a-z -> bits 0..25
            return 1 << UInt64(byte - 97)
        } else if byte >= 48 && byte <= 57 { // 0-9 -> bits 26..35
            return 1 << UInt64(26 + byte - 48)
        } else if byte == 46 { return 1 << 36 } // '.'
        else if byte == 45 { return 1 << 37 }   // '-'
        else if byte == 95 { return 1 << 38 }   // '_'
        return 0
    }

    @inline(__always)
    public static func queryMask(for lowerQuery: String) -> UInt64 {
        var mask: UInt64 = 0
        for b in lowerQuery.utf8 {
            if b < 128 {
                mask |= charBit(b)
            }
        }
        return mask
    }

    public func extractSearchKeys(for text: String, extraAlias: String? = nil) -> (searchable: String, initials: String, mask: UInt64) {
        ensureLoaded()
        var lower = ""
        lower.reserveCapacity(text.utf8.count)
        var pyFull = ""
        var pyInit = ""
        var mask: UInt64 = 0
        var hasCJK = false

        func process(_ source: String, appendToInitials: Bool) {
            for scalar in source.unicodeScalars {
                let v = Int(scalar.value)
                if v < 128 {
                    let b: UInt8 = (v >= 65 && v <= 90) ? UInt8(v + 32) : UInt8(v)
                    mask |= Self.charBit(b)
                    lower.unicodeScalars.append(UnicodeScalar(b))
                } else if v >= Self.cjkStart && v <= Self.cjkEnd {
                    hasCJK = true
                    let off = v - Self.cjkStart
                    let initByte = cjkInitial[off]
                    if initByte != 0 {
                        mask |= Self.charBit(initByte)
                        if appendToInitials {
                            pyInit.unicodeScalars.append(UnicodeScalar(initByte))
                        }
                        let syl = syllablePool[Int(cjkPinyinID[off])]
                        for sb in syl.utf8 {
                            mask |= Self.charBit(sb)
                        }
                        pyFull.append(syl)
                    }
                    lower.unicodeScalars.append(scalar)
                } else {
                    lower.unicodeScalars.append(scalar)
                }
            }
        }

        process(text, appendToInitials: true)
        if let alias = extraAlias, !alias.isEmpty, alias.caseInsensitiveCompare(text) != .orderedSame {
            lower.append(" ")
            process(alias, appendToInitials: false)
        }

        let searchable = hasCJK ? (lower + " " + pyFull) : lower
        return (searchable, pyInit, mask)
    }

    // MARK: - Table Construction & Binary Disk Cache

    private func buildTable() {
        var pool: [String] = [""]
        var syllableToID: [String: UInt16] = ["": 0]
        var ids = [UInt16](repeating: 0, count: Self.cjkCount)
        var initials = [UInt8](repeating: 0, count: Self.cjkCount)

        let chunkSize = 256
        var idx = 0
        while idx < Self.cjkCount {
            let end = min(idx + chunkSize, Self.cjkCount)
            var chunkStr = ""
            chunkStr.reserveCapacity((end - idx) * 2)
            for offset in idx..<end {
                if let scalar = UnicodeScalar(Self.cjkStart + offset) {
                    chunkStr.unicodeScalars.append(scalar)
                }
                chunkStr.append("\n")
            }
            let mutable = NSMutableString(string: chunkStr) as CFMutableString
            CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
            CFStringTransform(mutable, nil, kCFStringTransformStripCombiningMarks, false)
            let lines = (mutable as String).split(separator: "\n", omittingEmptySubsequences: false)
            for i in 0..<(end - idx) {
                guard i < lines.count else { continue }
                let clean = lines[i].lowercased().filter { $0 >= "a" && $0 <= "z" }
                guard let first = clean.utf8.first else { continue }
                initials[idx + i] = first
                if let existing = syllableToID[clean] {
                    ids[idx + i] = existing
                } else {
                    let newID = UInt16(pool.count)
                    pool.append(clean)
                    syllableToID[clean] = newID
                    ids[idx + i] = newID
                }
            }
            idx = end
        }

        self.syllablePool = pool
        self.cjkPinyinID = ids
        self.cjkInitial = initials
    }

    private func saveToDisk() {
        let url = Self.cacheFileURL
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var data = Data()
        data.reserveCapacity(Self.cjkCount * 3 + 4096)

        // Magic "DTPY" + pool byte length + pool UTF-8 ("\n" joined) + cjkPinyinID + cjkInitial
        data.append(contentsOf: [0x44, 0x54, 0x50, 0x59])
        let poolData = Data(syllablePool.joined(separator: "\n").utf8)
        var poolLen = UInt32(poolData.count).littleEndian
        withUnsafeBytes(of: &poolLen) { data.append(contentsOf: $0) }
        data.append(poolData)
        cjkPinyinID.withUnsafeBytes { data.append(contentsOf: $0) }
        cjkInitial.withUnsafeBytes { data.append(contentsOf: $0) }

        try? data.write(to: url, options: .atomic)
    }

    private func loadFromDisk() -> Bool {
        guard let data = try? Data(contentsOf: Self.cacheFileURL),
              data.count > 8,
              data[0] == 0x44, data[1] == 0x54, data[2] == 0x50, data[3] == 0x59 else {
            return false
        }
        let poolLen = data.subdata(in: 4..<8).withUnsafeBytes {
            UInt32(littleEndian: $0.load(as: UInt32.self))
        }
        let poolStart = 8
        let poolEnd = poolStart + Int(poolLen)
        let idsBytes = Self.cjkCount * MemoryLayout<UInt16>.size
        let initBytes = Self.cjkCount * MemoryLayout<UInt8>.size
        guard data.count == poolEnd + idsBytes + initBytes else {
            return false
        }

        guard let poolStr = String(data: data.subdata(in: poolStart..<poolEnd), encoding: .utf8) else {
            return false
        }
        let pool = poolStr.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard !pool.isEmpty else { return false }

        var ids = [UInt16](repeating: 0, count: Self.cjkCount)
        ids.withUnsafeMutableBytes { dest in
            _ = data.copyBytes(to: dest, from: poolEnd..<(poolEnd + idsBytes))
        }
        var initials = [UInt8](repeating: 0, count: Self.cjkCount)
        initials.withUnsafeMutableBytes { dest in
            _ = data.copyBytes(to: dest, from: (poolEnd + idsBytes)..<(poolEnd + idsBytes + initBytes))
        }

        self.syllablePool = pool
        self.cjkPinyinID = ids
        self.cjkInitial = initials
        return true
    }
}
