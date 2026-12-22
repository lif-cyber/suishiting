import Foundation
import Compression

/// 轻量 ZIP 读取器（只读、无需解压全部内容），用于直接解析 APK 内部文件。
/// 支持：store(0) / deflate(8)，不支持 zip64 与加密条目。
struct ZipEntry {
    let name: String
    let method: UInt16
    let compressedSize: Int
    let uncompressedSize: Int
    let localHeaderOffset: Int
}

enum ZipError: LocalizedError {
    case notAZip
    case badEntry(String)
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .notAZip: return "不是有效的 APK / ZIP 文件"
        case .badEntry(let n): return "压缩包条目损坏：\(n)"
        case .unsupported(let s): return s
        }
    }
}

struct ZipArchive {
    private let bytes: [UInt8]
    private(set) var entries: [ZipEntry] = []
    private var index: [String: Int] = [:]

    init(url: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        self.bytes = [UInt8](data)
        try parseDirectory()
    }

    init(data: Data) throws {
        self.bytes = [UInt8](data)
        try parseDirectory()
    }

    // MARK: - 目录解析

    private mutating func parseDirectory() throws {
        guard bytes.count > 22 else { throw ZipError.notAZip }
        // 从尾部向前找 EOCD 签名 0x06054b50
        let minPos = max(0, bytes.count - 66_000)
        var eocd = -1
        var i = bytes.count - 22
        while i >= minPos {
            if u32(i) == 0x0605_4b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.notAZip }

        let entryCount = Int(u16(eocd + 10))
        var offset = Int(u32(eocd + 16))
        guard offset >= 0, offset < bytes.count else { throw ZipError.notAZip }

        entries.reserveCapacity(entryCount)
        for _ in 0..<entryCount {
            guard offset + 46 <= bytes.count, u32(offset) == 0x0201_4b50 else { break }
            let method = u16(offset + 10)
            let compSize = Int(u32(offset + 20))
            let uncompSize = Int(u32(offset + 24))
            let nameLen = Int(u16(offset + 28))
            let extraLen = Int(u16(offset + 30))
            let commentLen = Int(u16(offset + 32))
            let localOffset = Int(u32(offset + 42))

            guard offset + 46 + nameLen <= bytes.count else { break }
            let nameBytes = Array(bytes[(offset + 46)..<(offset + 46 + nameLen)])
            let name = String(decoding: nameBytes, as: UTF8.self)
            if !name.hasSuffix("/") {
                index[name] = entries.count
                entries.append(ZipEntry(name: name,
                                        method: method,
                                        compressedSize: compSize,
                                        uncompressedSize: uncompSize,
                                        localHeaderOffset: localOffset))
            }
            offset += 46 + nameLen + extraLen + commentLen
        }
        if entries.isEmpty { throw ZipError.notAZip }
    }

    // MARK: - 读取

    func contains(_ name: String) -> Bool { index[name] != nil }

    var names: [String] { entries.map(\.name) }

    func read(_ name: String) throws -> Data {
        guard let idx = index[name] else { throw ZipError.badEntry(name) }
        return try read(entries[idx])
    }

    func read(_ entry: ZipEntry) throws -> Data {
        let lh = entry.localHeaderOffset
        guard lh + 30 <= bytes.count, u32(lh) == 0x0403_4b50 else {
            throw ZipError.badEntry(entry.name)
        }
        let nameLen = Int(u16(lh + 26))
        let extraLen = Int(u16(lh + 28))
        let start = lh + 30 + nameLen + extraLen
        let end = start + entry.compressedSize
        guard end <= bytes.count, start <= end else { throw ZipError.badEntry(entry.name) }
        let payload = Data(bytes[start..<end])

        switch entry.method {
        case 0:
            return payload
        case 8:
            return try Inflate.rawDeflate(payload, expectedSize: entry.uncompressedSize, name: entry.name)
        default:
            throw ZipError.unsupported("不支持的压缩方式 \(entry.method)：\(entry.name)")
        }
    }

    /// 按前缀匹配第一个条目并读取
    func readFirst(matching prefixes: [String]) -> Data? {
        for p in prefixes {
            for e in entries where e.name.hasPrefix(p) {
                if let d = try? read(e) { return d }
            }
        }
        return nil
    }

    // MARK: - 字节工具

    private func u16(_ o: Int) -> UInt16 {
        guard o + 2 <= bytes.count else { return 0 }
        return UInt16(bytes[o]) | (UInt16(bytes[o + 1]) << 8)
    }

    private func u32(_ o: Int) -> UInt32 {
        guard o + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[o])
            | (UInt32(bytes[o + 1]) << 8)
            | (UInt32(bytes[o + 2]) << 16)
            | (UInt32(bytes[o + 3]) << 24)
    }
}

enum Inflate {
    /// 使用系统 Compression 框架做 raw DEFLATE 解压
    static func rawDeflate(_ src: Data, expectedSize: Int, name: String) throws -> Data {
        guard !src.isEmpty else { return Data() }
        var input = src
        // 少数写入器会带 zlib 头，探测后去掉，保证 raw deflate 解码
        if input.count > 2 {
            let b0 = input[input.startIndex]
            let b1 = input[input.startIndex + 1]
            let header = (Int(b0) << 8) | Int(b1)
            if (b0 & 0x0F) == 8 && header % 31 == 0 {
                input = input.dropFirst(2)
            }
        }

        let capacity = max(expectedSize, src.count * 4, 4096)
        var dst = Data(count: capacity)
        let written = dst.withUnsafeMutableBytes { dstRaw -> Int in
            guard let dstPtr = dstRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return input.withUnsafeBytes { srcRaw -> Int in
                guard let srcPtr = srcRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(dstPtr, capacity, srcPtr, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { throw ZipError.badEntry(name) }
        return Data(dst.prefix(written))
    }
}
