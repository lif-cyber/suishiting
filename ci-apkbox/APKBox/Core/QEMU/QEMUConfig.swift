import Foundation

/// QEMU 虚拟机配置 + aarch64 命令行生成（对应 UTM 的 UTMQemuConfiguration）
struct QEMUConfig: Codable, Equatable {
    var name: String = "Android"
    var cpuCount: Int = 4
    var memoryMB: Int = 3072
    var imageName: String = ""
    var diskInterface: String = "virtio-blk-pci"
    var machine: String = "virt"
    var cpuModel: String = "max"
    var biosMode: String = "uefi"          // uefi / none
    var gpu: String = "virtio-gpu-pci"
    var network: String = "user"
    var adbPort: Int = 5555
    var snapshot: Bool = false
    var extraArgs: String = ""

    /// BIOS 文件（随 App 打包，来自 UTM 的 QEMU_EFI.fd）
    static let biosFileName = "QEMU_EFI.fd"

    /// 生成传给 qemu_main 的参数数组（argv）
    func arguments(imagePath: String, biosPath: String?) -> [String] {
        var args: [String] = []
        args.append("-M")
        args.append(machine + ",highmem=on")
        args.append("-cpu")
        args.append(cpuModel)
        args.append("-smp")
        args.append("\(cpuCount)")
        args.append("-m")
        args.append("\(memoryMB)")

        if biosMode == "uefi", let biosPath {
            args.append("-drive")
            args.append("if=pflash,format=raw,unit=0,readonly=on,file=\(biosPath)")
        }

        if !imagePath.isEmpty {
            args.append("-drive")
            args.append("file=\(imagePath),if=none,id=hd0,format=raw,cache=writeback")
            args.append("-device")
            args.append("\(diskInterface),drive=hd0")
        }

        // 图形：交给 UTM 的 MTKView 渲染层接管
        args.append("-device")
        args.append(gpu)
        args.append("-device")
        args.append("usb-kbd")
        args.append("-device")
        args.append("usb-tablet")
        args.append("-display")
        args.append("none")

        // 网络 + 端口转发，ADB 才能从 127.0.0.1:5555 连进来
        args.append("-nic")
        args.append("user,model=virtio-net-pci,hostfwd=tcp::\(adbPort)-:5555")

        // TCG 加速：无 JIT 时退化为解释器，极慢
        args.append("-accel")
        args.append("tcg,thread=multi,tb-size=2048")

        if snapshot {
            args.append("-snapshot")
        }

        let extra = extraArgs
            .split(separator: " ")
            .map(String.init)
            .filter { !$0.isEmpty }
        args.append(contentsOf: extra)
        return args
    }

    /// 给用户看的命令行预览（含可执行文件名）
    func commandPreview(imagePath: String, biosPath: String?) -> String {
        let list = ["qemu-system-aarch64"] + arguments(imagePath: imagePath, biosPath: biosPath)
        return list.map { arg in
            arg.contains(" ") ? "\"\(arg)\"" : arg
        }.joined(separator: " \\\n    ")
    }
}

/// 引擎安装状态
enum EngineInstallState: Equatable {
    case missing(String)
    case present(String)

    var text: String {
        switch self {
        case .missing(let s): return s
        case .present(let s): return s
        }
    }

    var isReady: Bool {
        if case .present = self { return true }
        return false
    }
}
