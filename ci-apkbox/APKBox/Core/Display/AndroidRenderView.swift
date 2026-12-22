import SwiftUI
import UIKit
import Metal
import MetalKit

/// Metal 画面渲染器：把 QEMU 的帧缓冲纹理贴到一个 aspect-fit 的平面上。
/// 着色器在运行时编译，不依赖 .metal 资源文件，方便直接丢进工程。
final class AndroidRenderView: MTKView, MTKViewDelegate {

    private var commandQueue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var sampler: MTLSamplerState?
    private var texture: MTLTexture?
    private var textureIsBGRA = false

    private let pool = FramePool()
    private var pendingFrame: FrameBuffer?
    private let frameLock = NSLock()

    /// 画面实际显示区域（aspect-fit 后的矩形），触摸坐标要按这个换算
    private(set) var videoRect: CGRect = .zero
    private(set) var fps: Double = 0
    var onFPSUpdate: ((Double, CGSize) -> Void)?

    private var frameCount = 0
    private var lastFPSStamp = Date()

    // MARK: - 初始化

    init() {
        let device = MTLCreateSystemDefaultDevice()
        super.init(frame: .zero, device: device)
        self.delegate = self
        self.colorPixelFormat = .bgra8Unorm
        self.framebufferOnly = false
        self.isOpaque = true
        self.clearColor = MTLClearColor(red: 0.02, green: 0.02, blue: 0.03, alpha: 1)
        self.preferredFramesPerSecond = 60
        self.enableSetNeedsDisplay = false
        self.isPaused = false
        self.contentMode = .scaleAspectFit
        bindResources()
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) 未实现")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateVideoRect(drawableSize: CGSize(width: bounds.width * UIScreen.main.scale,
                                             height: bounds.height * UIScreen.main.scale))
    }

    private func bindResources() {
        guard let device else { return }
        commandQueue = device.makeCommandQueue()
        pipeline = Self.makePipeline(device: device, pixelFormat: colorPixelFormat)
        let desc = MTLSamplerDescriptor()
        desc.minFilter = .linear
        desc.magFilter = .linear
        desc.sAddressMode = .clampToEdge
        desc.tAddressMode = .clampToEdge
        sampler = device.makeSamplerState(descriptor: desc)
    }

    private static func makePipeline(device: MTLDevice, pixelFormat: MTLPixelFormat) -> MTLRenderPipelineState? {
        let source = """
        #include <metal_stdlib>
        using namespace metal;

        struct VOut {
            float4 position [[position]];
            float2 uv;
        };

        vertex VOut v_main(uint vid [[vertex_id]], constant float2 &scale [[buffer(0)]]) {
            float2 pos[4] = { float2(-1.0, -1.0), float2(1.0, -1.0),
                              float2(-1.0,  1.0), float2(1.0,  1.0) };
            float2 uv[4]  = { float2(0.0, 1.0), float2(1.0, 1.0),
                              float2(0.0, 0.0), float2(1.0, 0.0) };
            VOut out;
            out.position = float4(pos[vid] * scale, 0.0, 1.0);
            out.uv = uv[vid];
            return out;
        }

        fragment float4 f_main(VOut in [[stage_in]],
                               texture2d<float> tex [[texture(0)]],
                               sampler samp [[sampler(0)]]) {
            return tex.sample(samp, in.uv);
        }
        """
        do {
            let library = try device.makeLibrary(source: source, options: nil)
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = library.makeFunction(name: "v_main")
            desc.fragmentFunction = library.makeFunction(name: "f_main")
            desc.colorAttachments[0].pixelFormat = pixelFormat
            desc.colorAttachments[0].isBlendingEnabled = false
            return try device.makeRenderPipelineState(descriptor: desc)
        } catch {
            assertionFailure("Metal 管线编译失败：\(error)")
            return nil
        }
    }

    /// 触摸回调：(guest 像素坐标, 是否按下)
    var onTouch: ((CGPoint, Bool) -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        handleTouches(touches, down: true)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        handleTouches(touches, down: true)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        handleTouches(touches, down: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        handleTouches(touches, down: false)
    }

    private func handleTouches(_ touches: Set<UITouch>, down: Bool) {
        guard let touch = touches.first else { return }
        let point = touch.location(in: self)
        guard let guest = guestPoint(from: point) else { return }
        onTouch?(guest, down)
    }

    // MARK: - 投帧

    func present(_ frame: FrameBuffer) {
        frameLock.lock()
        pendingFrame = frame
        frameLock.unlock()
    }

    // MARK: - 渲染

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        updateVideoRect(drawableSize: size)
    }

    func draw(in view: MTKView) {
        guard let device,
              let queue = commandQueue,
              let pipeline,
              let sampler,
              let descriptor = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let commandBuffer = queue.makeCommandBuffer() else { return }

        // 有新帧就上传纹理
        frameLock.lock()
        let incoming = pendingFrame
        pendingFrame = nil
        frameLock.unlock()

        if let incoming, !incoming.isEmpty {
            upload(incoming, device: device)
            frameCount += 1
            let now = Date()
            let elapsed = now.timeIntervalSince(lastFPSStamp)
            if elapsed >= 0.5 {
                fps = Double(frameCount) / elapsed
                frameCount = 0
                lastFPSStamp = now
                onFPSUpdate?(fps, CGSize(width: incoming.width, height: incoming.height))
            }
        }

        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) {
            if let texture {
                var scale = aspectScale(textureSize: CGSize(width: texture.width, height: texture.height),
                                        drawableSize: view.drawableSize)
                encoder.setRenderPipelineState(pipeline)
                encoder.setVertexBytes(&scale, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
                encoder.setFragmentTexture(texture, index: 0)
                encoder.setFragmentSamplerState(sampler, index: 0)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }
            encoder.endEncoding()
        }
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func upload(_ frame: FrameBuffer, device: MTLDevice) {
        let desired: MTLPixelFormat = frame.isBGRA ? .bgra8Unorm : .rgba8Unorm
        if texture == nil || texture!.width != frame.width || texture!.height != frame.height
            || textureIsBGRA != frame.isBGRA {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: desired,
                                                                width: frame.width,
                                                                height: frame.height,
                                                                mipmapped: false)
            desc.usage = [.shaderRead]
            desc.storageMode = .shared
            texture = device.makeTexture(descriptor: desc)
            textureIsBGRA = frame.isBGRA
        }
        guard let texture else { return }
        let region = MTLRegionMake2D(0, 0, frame.width, frame.height)
        frame.pixels.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                texture.replace(region: region, mipmapLevel: 0, withBytes: base, bytesPerRow: frame.bytesPerRow)
            }
        }
    }

    private func aspectScale(textureSize: CGSize, drawableSize: CGSize) -> SIMD2<Float> {
        guard textureSize.width > 0, textureSize.height > 0,
              drawableSize.width > 0, drawableSize.height > 0 else { return SIMD2<Float>(1, 1) }
        let textureAspect = textureSize.width / textureSize.height
        let viewAspect = drawableSize.width / drawableSize.height
        if textureAspect > viewAspect {
            return SIMD2<Float>(1, Float(viewAspect / textureAspect))
        } else {
            return SIMD2<Float>(Float(textureAspect / viewAspect), 1)
        }
    }

    private func updateVideoRect(drawableSize: CGSize) {
        guard drawableSize.width > 0, drawableSize.height > 0 else { return }
        let scale = UIScreen.main.scale
        let size = CGSize(width: drawableSize.width / scale, height: drawableSize.height / scale)
        var rect = CGRect(origin: .zero, size: size)
        if let texture {
            let textureAspect = CGFloat(texture.width) / CGFloat(texture.height)
            let viewAspect = size.width / size.height
            if textureAspect > viewAspect {
                let height = size.width / textureAspect
                rect = CGRect(x: 0, y: (size.height - height) / 2, width: size.width, height: height)
            } else {
                let width = size.height * textureAspect
                rect = CGRect(x: (size.width - width) / 2, y: 0, width: width, height: size.height)
            }
        }
        videoRect = rect
    }

    /// 把 view 坐标换算成 guest 像素坐标
    func guestPoint(from location: CGPoint) -> CGPoint? {
        guard videoRect.width > 0, let texture else { return nil }
        guard videoRect.contains(location) else { return nil }
        let nx = (location.x - videoRect.minX) / videoRect.width
        let ny = (location.y - videoRect.minY) / videoRect.height
        return CGPoint(x: nx * CGFloat(texture.width), y: ny * CGFloat(texture.height))
    }
}
