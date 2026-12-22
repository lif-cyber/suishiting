import Foundation

/// APK 解析：真读 zip + 二进制 AndroidManifest，提取包名、版本、权限、启动 Activity、图标与 ABI。
enum APKParser {

    struct Result {
        var info: APKInfo
        var iconData: Data?
    }

    static func parse(url: URL) throws -> Result {
        let archive = try ZipArchive(url: url)
        let manifestData = try archive.read("AndroidManifest.xml")
        let xml = BinaryXML(data: manifestData)
        let elements = xml.elements()

        let manifest = elements.first { $0.name == "manifest" }
        let app = elements.first { $0.name == "application" }
        let usesSDK = elements.first { $0.name == "uses-sdk" }

        let packageName = manifest?.attr("package") ?? "unknown.package"
        let versionName = manifest?.attr("versionName") ?? "1.0"
        let versionCode = manifest?.attr("versionCode") ?? "1"
        let minSDK = usesSDK?.attr("minSdkVersion") ?? "-"
        let targetSDK = usesSDK?.attr("targetSdkVersion") ?? "-"

        // 启动 Activity：优先带 MAIN + LAUNCHER 的
        var launch = ""
        var pendingActivity = ""
        var inActivity = false
        var hasMain = false
        for el in elements {
            if el.name == "activity" || el.name == "activity-alias" {
                pendingActivity = el.attr("name") ?? ""
                inActivity = true
                hasMain = false
            } else if el.name == "intent-filter" && inActivity {
                continue
            } else if el.name == "action" && inActivity {
                let n = (el.attr("name") ?? "").lowercased()
                if n.hasSuffix(".main") { hasMain = true }
            } else if el.name != "intent-filter" && el.name != "action" && el.name != "category" {
                if inActivity && hasMain && launch.isEmpty { launch = pendingActivity }
                inActivity = false
            }
        }
        if launch.isEmpty { launch = pendingActivity }

        // 权限
        let permissions = elements
            .filter { $0.name == "uses-permission" || $0.name == "uses-permission-sdk-23" }
            .compactMap { $0.attr("name") }
            .map { $0.replacingOccurrences(of: "android.permission.", with: "") }
            .uniqued()

        // 应用名（资源引用时退化为包名末段）
        var label = app?.attr("label") ?? ""
        if label.hasPrefix("@") || label.isEmpty {
            label = packageName.split(separator: ".").last.map(String.init) ?? packageName
            let head = String(label.prefix(1)).uppercased()
            label = head + String(label.dropFirst())
        }

        // ABI
        var abis: Set<String> = []
        for n in archive.names where n.hasPrefix("lib/") {
            let parts = n.split(separator: "/")
            if parts.count > 2 { abis.insert(String(parts[1])) }
        }

        // 图标：优先 mipmap 里最大的 png / webp
        let iconData = bestIcon(in: archive)

        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

        let info = APKInfo(packageName: packageName,
                           displayName: label,
                           versionName: versionName,
                           versionCode: versionCode,
                           launchActivity: launch,
                           minSDK: minSDK,
                           targetSDK: targetSDK,
                           permissions: permissions,
                           abis: Array(abis).sorted(),
                           fileName: url.lastPathComponent,
                           fileSize: size,
                           importedAt: Date(),
                           iconFileName: nil)
        return Result(info: info, iconData: iconData)
    }

    private static func bestIcon(in archive: ZipArchive) -> Data? {
        let candidates = archive.entries.filter { e in
            let n = e.name.lowercased()
            guard n.hasPrefix("res/") else { return false }
            guard n.hasSuffix(".png") || n.hasSuffix(".webp") || n.hasSuffix(".jpg") else { return false }
            let base = (n as NSString).lastPathComponent
            return base.contains("ic_launcher") || base.contains("icon") || base.contains("appicon")
        }
        let sorted = candidates.sorted { $0.uncompressedSize > $1.uncompressedSize }
        for e in sorted.prefix(6) {
            if let d = try? archive.read(e), d.count > 64 { return d }
        }
        // 兜底：任意较大 png
        let any = archive.entries
            .filter { $0.name.lowercased().hasSuffix(".png") && $0.uncompressedSize > 2000 }
            .sorted { $0.uncompressedSize > $1.uncompressedSize }
        for e in any.prefix(3) {
            if let d = try? archive.read(e) { return d }
        }
        return nil
    }
}

extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
