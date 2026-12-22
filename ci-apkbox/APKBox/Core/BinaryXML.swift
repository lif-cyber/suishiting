import Foundation

/// Android 二进制 XML（AXML）解析器：用于读取 APK 内的 AndroidManifest.xml
/// 只实现提取元素 / 属性所需的最小集合。
final class BinaryXML {
    struct Attribute {
        let name: String
        let value: String
        let rawValue: String?
    }

    struct Element {
        let name: String
        let attributes: [Attribute]
        let depth: Int

        func attr(_ key: String) -> String? {
            attributes.first { $0.name == key }?.value
        }
    }

    private let bytes: [UInt8]
    private var strings: [String] = []

    init(data: Data) {
        self.bytes = [UInt8](data)
        parseStringPool()
    }

    // MARK: - 字符串池

    private func parseStringPool() {
        guard bytes.count > 8, u16(0) == 0x0003 else { return }
        var offset = Int(u16(2)) // 跳过文件头
        let total = min(bytes.count, Int(u32(4)))
        while offset + 8 <= total {
            let type = u16(offset)
            let headerSize = Int(u16(offset + 2))
            let chunkSize = Int(u32(offset + 4))
            if chunkSize <= 0 || offset + chunkSize > total { break }
            if type == 0x0001 {
                strings = readStringPool(chunkOffset: offset, headerSize: headerSize, chunkSize: chunkSize)
                return
            }
            offset += chunkSize
        }
    }

    private func readStringPool(chunkOffset: Int, headerSize: Int, chunkSize: Int) -> [String] {
        let count = Int(u32(chunkOffset + 8))
        let flags = u32(chunkOffset + 16)
        let stringsStart = Int(u32(chunkOffset + 20))
        let isUTF8 = (flags & 0x100) != 0
        guard count > 0, count < 200_000 else { return [] }

        var result: [String] = []
        result.reserveCapacity(count)
        let offsetsBase = chunkOffset + headerSize
        let dataBase = chunkOffset + stringsStart
        let dataEnd = min(bytes.count, chunkOffset + chunkSize)

        for i in 0..<count {
            let offPos = offsetsBase + i * 4
            guard offPos + 4 <= bytes.count else { break }
            var p = dataBase + Int(u32(offPos))
            guard p < dataEnd else { result.append(""); continue }

            if isUTF8 {
                // UTF-16 长度（跳过）
                if bytes[p] & 0x80 != 0 { p += 2 } else { p += 1 }
                guard p < dataEnd else { result.append(""); continue }
                var len = Int(bytes[p])
                if len & 0x80 != 0 {
                    len = ((len & 0x7F) << 8) | Int(bytes[p + 1])
                    p += 2
                } else {
                    p += 1
                }
                let end = min(p + len, dataEnd)
                guard end >= p else { result.append(""); continue }
                result.append(String(decoding: bytes[p..<end], as: UTF8.self))
            } else {
                var len = Int(u16(p))
                p += 2
                if len & 0x8000 != 0 {
                    len = ((len & 0x7FFF) << 16) | Int(u16(p))
                    p += 2
                }
                let end = min(p + len * 2, dataEnd)
                guard end >= p else { result.append(""); continue }
                var units: [UInt16] = []
                var q = p
                while q + 1 < end {
                    units.append(UInt16(bytes[q]) | (UInt16(bytes[q + 1]) << 8))
                    q += 2
                }
                result.append(String(decoding: units, as: UTF16.self))
            }
        }
        return result
    }

    private func string(_ index: Int) -> String {
        guard index >= 0 && index < strings.count else { return "" }
        return strings[index]
    }

    // MARK: - 元素遍历

    func elements() -> [Element] {
        guard bytes.count > 8 else { return [] }
        var result: [Element] = []
        var offset = Int(u16(2))
        let total = min(bytes.count, Int(u32(4)))
        var depth = 0

        while offset + 8 <= total {
            let type = u16(offset)
            let chunkSize = Int(u32(offset + 4))
            if chunkSize <= 0 || offset + chunkSize > total { break }

            if type == 0x0102 { // START_ELEMENT
                depth += 1
                let nameIdx = Int(u32(offset + 20))
                let attrStart = Int(u16(offset + 24))
                let attrSize = Int(u16(offset + 26))
                let attrCount = Int(u16(offset + 28))
                var attrs: [Attribute] = []
                var a = offset + 20 + attrStart
                for _ in 0..<attrCount {
                    guard a + attrSize <= total, attrSize >= 20 else { break }
                    let nameIndex = Int(u32(a + 4))
                    let rawIndex = Int(u32(a + 8))
                    let dataType = bytes[a + 15]
                    let data = Int(u32(a + 16))
                    let attrName = string(nameIndex)
                    var value = ""
                    if rawIndex != -1 && rawIndex != 0xFFFF_FFFF {
                        value = string(rawIndex)
                    } else if dataType == 0x03 {
                        value = string(data)
                    } else if dataType == 0x12 {
                        value = data != 0 ? "true" : "false"
                    } else if dataType == 0x10 || dataType == 0x11 {
                        value = dataType == 0x11 ? "0x" + String(data, radix: 16) : String(data)
                    } else {
                        value = data == 0xFFFF_FFFF ? "" : String(data)
                    }
                    attrs.append(Attribute(name: attrName,
                                           value: value,
                                           rawValue: rawIndex == 0xFFFF_FFFF ? nil : string(rawIndex)))
                    a += attrSize
                }
                result.append(Element(name: string(nameIdx), attributes: attrs, depth: depth))
            } else if type == 0x0103 { // END_ELEMENT
                depth -= 1
            }
            offset += chunkSize
        }
        return result
    }

    private func u16(_ o: Int) -> UInt16 {
        guard o + 2 <= bytes.count else { return 0 }
        return UInt16(bytes[o]) | (UInt16(bytes[o + 1]) << 8)
    }

    private func u32(_ o: Int) -> UInt32 {
        guard o + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[o]) | (UInt32(bytes[o + 1]) << 8)
            | (UInt32(bytes[o + 2]) << 16) | (UInt32(bytes[o + 3]) << 24)
    }
}
