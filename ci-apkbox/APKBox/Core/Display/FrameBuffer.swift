import Foundation

/// 一帧 QEMU 画面
struct FrameBuffer {
    var width: Int
    var height: Int
    var bytesPerRow: Int
    /// 像素数据（RGBA/BGRA 均按 4 字节一像素处理，16 位格式由桥层负责转 32 位）
    var pixels: Data
    var sequence: UInt64
    /// true 表示数据是 BGRA（需要交换 R/B）
    var isBGRA: Bool

    var isEmpty: Bool { width <= 0 || height <= 0 || pixels.isEmpty }
}

/// 线程安全的双缓冲帧池：QEMU 线程写、渲染线程读，互不阻塞
final class FramePool {
    private let lock = NSLock()
    private var pending: FrameBuffer?
    private var lastSequence: UInt64 = 0

    func push(_ frame: FrameBuffer) {
        lock.lock()
        pending = frame
        lock.unlock()
    }

    /// 取一帧「比上次更新的」画面，没有新帧返回 nil
    func takeNewer() -> FrameBuffer? {
        lock.lock()
        defer { lock.unlock() }
        guard let frame = pending, frame.sequence > lastSequence else { return nil }
        lastSequence = frame.sequence
        return frame
    }

    var hasFrame: Bool {
        lock.lock()
        defer { lock.unlock() }
        return pending != nil
    }
}
