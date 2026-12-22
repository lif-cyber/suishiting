import Foundation
import Darwin

/// 运行引擎抽象层：换 QEMU 还是别的实现，App 上层不用改。
protocol AndroidRuntime: AnyObject {
    var name: String { get }
    var detail: String { get }
    func prepare(profile: VMProfile, imagePath: String) async throws
    func install(_ app: APKInfo, apkPath: String, progress: ((Double) -> Void)?) async throws
    func shutdown()
}

// MARK: - JIT 能力探测

enum JITProbe {
    /// 尝试申请可读写可执行内存，判断 W^X 是否放开（等价于有没有 JIT）
    static func isAvailable() -> Bool {
        let page = Int(getpagesize())
        guard let ptr = mmap(nil, page, PROT_READ | PROT_WRITE,
                             MAP_PRIVATE | MAP_ANON, -1, 0),
              ptr != MAP_FAILED else { return false }
        defer { munmap(ptr, page) }
        return mprotect(ptr, page, PROT_READ | PROT_WRITE | PROT_EXEC) == 0
    }

    static var summary: String {
        isAvailable()
            ? "JIT 已开启：TCG 可以即时编译，安卓可用"
            : "无 JIT：TCG 只能解释执行，安卓开机可能要十几分钟。建议用 SideStore / StikDebug 打开 JIT"
    }
}

// MARK: - 注册表

final class RuntimeRegistry {
    static let shared = RuntimeRegistry()
    let qemu = QEMURuntime()

    var primary: AndroidRuntime { qemu }
    var hasJIT: Bool { JITProbe.isAvailable() }
}
