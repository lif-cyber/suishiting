import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 备份
//
// 免费签名 7 天到期，换手机、重装、换签名工具都可能把 App 沙盒清空。
// 收藏、歌单、最近播放、搜索词频全在这里面，丢了是补不回来的。
//
// 本地音乐**只记数量、不备路径**：音频文件在 App 沙盒里，
// 换个设备那些绝对路径全是无效的，带过去只会多出几首点了没反应的歌。

struct Backup: Codable {
    var version: Int = 1
    var exportedAt: Date = Date()

    var favorites: [Song] = []
    var playlists: [Playlist] = []
    var recent: [Song] = []
    var searchWords: [String: Int] = [:]
    var prefs: Prefs = Prefs()
    /// 只用来在导入后提示「有几首本地歌需要重新导一次」
    var localCount: Int = 0
}

struct RestoreReport {
    var favorites = 0
    var playlists = 0
    var recent = 0
    var words = 0

    var total: Int { favorites + playlists + recent + words }

    var summary: String {
        guard total > 0 else { return "备份里没有新内容（本地已经有了）" }
        var parts: [String] = []
        if favorites > 0 { parts.append("收藏 \(favorites)") }
        if playlists > 0 { parts.append("歌单 \(playlists)") }
        if recent > 0 { parts.append("最近 \(recent)") }
        if words > 0 { parts.append("搜索词 \(words)") }
        return "已合并：" + parts.joined(separator: " · ")
    }
}

enum BackupService {
    static func make() -> Backup {
        let lib = Library.shared
        return Backup(
            favorites: lib.favorites,
            playlists: lib.playlists,
            recent: lib.recent,
            searchWords: lib.searchWords,
            prefs: lib.prefs,
            localCount: lib.localSongs.count
        )
    }

    static func encode(_ backup: Backup) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(backup)
    }

    static func decode(_ data: Data) throws -> Backup {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Backup.self, from: data)
    }

    /// 合并式恢复：以现有数据为准，把备份里有、本地没有的补进来。
    ///
    /// 不做「覆盖」是有意的——误点一次就把当前收藏清空，代价太大；
    /// 合并最坏情况是多一点重复（已经按 dedupeKey 去重），不会丢东西。
    @discardableResult
    static func merge(_ backup: Backup) -> RestoreReport {
        let lib = Library.shared
        var report = RestoreReport()

        var favKeys = Set(lib.favorites.map { $0.dedupeKey })
        for song in backup.favorites where favKeys.insert(song.dedupeKey).inserted {
            lib.favorites.append(song)
            report.favorites += 1
        }

        // 歌单按名字对齐：同名的把缺的歌补进去，不重名的整个搬过来
        for incoming in backup.playlists {
            if let i = lib.playlists.firstIndex(where: { $0.name == incoming.name }) {
                var keys = Set(lib.playlists[i].songs.map { $0.dedupeKey })
                let before = lib.playlists[i].songs.count
                for song in incoming.songs where keys.insert(song.dedupeKey).inserted {
                    lib.playlists[i].songs.append(song)
                }
                if lib.playlists[i].songs.count > before { report.playlists += 1 }
            } else {
                lib.playlists.append(incoming)
                report.playlists += 1
            }
        }

        var recKeys = Set(lib.recent.map { $0.dedupeKey })
        for song in backup.recent where recKeys.insert(song.dedupeKey).inserted {
            lib.recent.append(song)
            report.recent += 1
        }
        // 和正常的 pushRecent 保持一致，别让合并把列表撑爆
        if lib.recent.count > 200 { lib.recent = Array(lib.recent.prefix(200)) }

        for (word, count) in backup.searchWords {
            lib.searchWords[word, default: 0] += count
            report.words += 1
        }

        lib.flush()
        return report
    }
}

/// `.fileExporter` 需要一个 FileDocument
struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
