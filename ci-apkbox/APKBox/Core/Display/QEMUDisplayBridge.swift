import Foundation
import UIKit

/// Swift 侧的显示/输入桥：全部通过 dlsym 调 Bridge/apkbox_bridge.c 导出的稳定 C 接口。
/// 找不到符号或没有 QEMU 时 isAvailable = false，界面显示「无画面信号」，不会崩。
final class QEMUDisplayBridge {

    static let shared = QEMUDisplayBridge()

    private typealias AttachFn = @convention(c) () -> Int32
    private typealias DetachFn = @convention(c) () -> Void
    private typealias FrameFn = @convention(c) (UnsafeMutablePointer<UnsafePointer<UInt8>?>?,
                                                UnsafeMutablePointer<UInt32>?,
                                                UnsafeMutablePointer<UInt32>?,
                                                UnsafeMutablePointer<UInt32>?,
                                                UnsafeMutablePointer<UInt64>?,
                                                UnsafeMutablePointer<Int32>?) -> Int32
    private typealias TouchFn = @convention(c) (Int32, Int32, Int32, Int32, Int32) -> Void
    private typealias KeyFn = @convention(c) (Int32, Int32) -> Void

    private var attachFn: AttachFn?
    private var detachFn: DetachFn?
    private var frameFn: FrameFn?
    private var touchFn: TouchFn?
    private var keyFn: KeyFn?

    private(set) var isAvailable = false
    private(set) var frameSize = CGSize.zero
    private var timer: Timer?
    private var lastSequence: UInt64 = 0

    /// Android linux input keycode
    enum Key: Int32 {
        case back = 158
        case home = 102
        case appSwitch = 580
        case power = 116
        case volumeUp = 115
        case volumeDown = 114
        case enter = 28
        case escape = 1
    }

    private init() {
        resolveSymbols()
    }

    private func resolveSymbols() {
        // 先在自己的进程里找（apkbox_bridge.c 编进主程序）
        let main = dlopen(nil, RTLD_NOW)
        // 再退到 QEMU framework
        let engine = QEMUEngine.frameworkPath().flatMap { dlopen($0, RTLD_NOW | RTLD_LOCAL) }

        for handle in [main, engine].compactMap({ $0 }) {
            if attachFn == nil, let sym = dlsym(handle, "apkbox_display_attach") {
                attachFn = unsafeBitCast(sym, to: AttachFn.self)
            }
            if detachFn == nil, let sym = dlsym(handle, "apkbox_display_detach") {
                detachFn = unsafeBitCast(sym, to: DetachFn.self)
            }
            if frameFn == nil, let sym = dlsym(handle, "apkbox_frame") {
                frameFn = unsafeBitCast(sym, to: FrameFn.self)
            }
            if touchFn == nil, let sym = dlsym(handle, "apkbox_touch") {
                touchFn = unsafeBitCast(sym, to: TouchFn.self)
            }
            if keyFn == nil, let sym = dlsym(handle, "apkbox_key") {
                keyFn = unsafeBitCast(sym, to: KeyFn.self)
            }
        }
        isAvailable = (attachFn != nil && frameFn != nil)
    }

    // MARK: - 挂载

    @discardableResult
    func attach() -> Bool {
        if attachFn == nil { resolveSymbols() }
        guard let attachFn else { return false }
        let rc = attachFn()
        return rc == 0
    }

    func detach() {
        stopPulling()
        detachFn?()
    }

    // MARK: - 拉帧

    func startPulling(onFrame: @escaping (FrameBuffer) -> Void) {
        stopPulling()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            guard let self, let frame = self.currentFrame() else { return }
            onFrame(frame)
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stopPulling() {
        timer?.invalidate()
        timer = nil
    }

    /// 取当前帧（拷贝一份，避免 QEMU 线程边画边读的撕裂）
    func currentFrame() -> FrameBuffer? {
        guard let frameFn else { return nil }
        var dataPtr: UnsafePointer<UInt8>?
        var w: UInt32 = 0
        var h: UInt32 = 0
        var stride: UInt32 = 0
        var seq: UInt64 = 0
        var bgra: Int32 = 0

        let rc = frameFn(&dataPtr, &w, &h, &stride, &seq, &bgra)
        guard rc == 0, let base = dataPtr, w > 0, h > 0, stride > 0 else { return nil }
        guard seq != lastSequence else { return nil }
        lastSequence = seq

        let bytes = Int(stride) * Int(h)
        let pixels = Data(bytes: base, count: bytes)
        frameSize = CGSize(width: Int(w), height: Int(h))
        return FrameBuffer(width: Int(w),
                           height: Int(h),
                           bytesPerRow: Int(stride),
                           pixels: pixels,
                           sequence: seq,
                           isBGRA: bgra != 0)
    }

    // MARK: - 输入

    /// point 是 guest 像素坐标
    func touch(at point: CGPoint, in size: CGSize, down: Bool) {
        guard let touchFn else { return }
        touchFn(Int32(point.x), Int32(point.y), Int32(size.width), Int32(size.height), down ? 1 : 0)
    }

    func send(_ key: Key, down: Bool) {
        keyFn?(key.rawValue, down ? 1 : 0)
    }

    /// 点一下（按下 + 抬起）
    func tap(_ key: Key) {
        send(key, down: true)
        send(key, down: false)
    }
}
