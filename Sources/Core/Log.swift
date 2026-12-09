import Foundation

// 落盘日志：出问题时至少能翻到现场，而不是只靠用户口述
enum Log {
    private static let queue = DispatchQueue(label: "log.write")
    private static let maxBytes = 256 * 1024

    static var fileURL: URL { Store.dir.appendingPathComponent("log.txt") }

    static func add(_ text: String) {
        let line = "[\(formatter.string(from: Date()))] \(text)\n"
        queue.async {
            guard let data = line.data(using: .utf8) else { return }
            let url = fileURL
            if let h = try? FileHandle(forWritingTo: url) {
                defer { try? h.close() }
                h.seekToEndOfFile()
                // 太大就截掉前半，别无限长
                if h.offsetInFile > UInt64(maxBytes) {
                    try? h.truncate(atOffset: 0)
                }
                h.write(data)
            } else {
                try? data.write(to: url)
            }
        }
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss"
        return f
    }()
}
