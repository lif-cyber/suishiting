import Foundation
import Darwin

/// QEMU 引擎动态加载器。
/// 关键点：这里**不强链接**任何 QEMU 符号，用 dlopen + dlsym 在运行时找，
/// 所以引擎没打进包里时 App 依然能正常编译、正常启动，只是状态显示「引擎未安装」。
enum QEMUEngine {

    static let frameworkRelativePath = "Frameworks/QEMU.framework/QEMU"
    /// UTM 的 sysroot 里 qemu 主入口的候选符号名
    private static let entrySymbols = ["qemu_main", "_qemu_main", "qemu_init"]

    private typealias MainFn = @convention(c) (Int32, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32

    // 运行期持有，避免 argv 被回收
    private static var argvPointer: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
    private static var handle: UnsafeMutableRawPointer?

    // MARK: - 查找

    static func frameworkPath() -> String? {
        let candidates: [String] = [
            Bundle.main.bundlePath + "/" + frameworkRelativePath,
            (Bundle.main.privateFrameworksPath ?? "") + "/QEMU.framework/QEMU",
            (Bundle.main.bundlePath as NSString).appendingPathComponent("Frameworks/QEMU.framework/QEMU")
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0) }
    }

    static func biosPath() -> String? {
        Bundle.main.path(forResource: "QEMU_EFI", ofType: "fd")
    }

    static func state() -> EngineInstallState {
        guard let path = frameworkPath() else {
            return .missing("引擎未安装：需把 QEMU.framework 放入 Frameworks/（见 docs/QEMU-INTEGRATION.md）")
        }
        return .present("引擎已就位：\(path.split(separator: "/").suffix(2).joined(separator: "/"))")
    }

    // MARK: - 启动

    /// 在独立线程里启动 QEMU。返回时表示已派发，不表示已开机完成。
    static func start(config: QEMUConfig, imagePath: String, biosPath: String?) throws {
        guard let path = frameworkPath() else { throw RuntimeError.engineNotInstalled }
        guard FileManager.default.fileExists(atPath: imagePath) else { throw RuntimeError.imageMissing }

        let h = dlopen(path, RTLD_NOW | RTLD_LOCAL)
        guard let h else {
            let message: String
            if let cstr = dlerror() { message = String(cString: cstr) } else { message = "未知错误" }
            throw RuntimeError.unsupported("QEMU.framework 加载失败：\(message)")
        }
        handle = h

        var entry: MainFn?
        for symbol in entrySymbols {
            if let sym = dlsym(h, symbol) {
                entry = unsafeBitCast(sym, to: MainFn.self)
                break
            }
        }
        guard let entry else {
            throw RuntimeError.unsupported("QEMU.framework 里找不到入口符号 qemu_main")
        }

        var args = ["qemu-system-aarch64"]
        args.append(contentsOf: config.arguments(imagePath: imagePath, biosPath: biosPath))

        // 组装 C 风格 argv
        let count = args.count
        let argv = UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>.allocate(capacity: count + 1)
        for (i, arg) in args.enumerated() {
            argv[i] = strdup(arg)
        }
        argv[count] = nil
        argvPointer = argv

        let thread = Thread {
            _ = entry(Int32(count), argv)
        }
        thread.stackSize = 8 * 1024 * 1024
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    static func stop() {
        guard let h = handle, let sym = dlsym(h, "qemu_system_shutdown_request") else { return }
        typealias ShutdownFn = @convention(c) (Int32) -> Void
        let fn = unsafeBitCast(sym, to: ShutdownFn.self)
        fn(1) // SHUTDOWN_CAUSE_HOST_SIGNAL
    }
}
