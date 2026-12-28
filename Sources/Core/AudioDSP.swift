import AVFoundation
import MediaToolbox

/// 可选音质增强（默认关）：挂在 AVPlayerItem.audioMix 上的 MTAudioProcessingTap。
/// 不替换 AVPlayer，所以后台播放、锁屏控制、Now Playing 全部原样保留。
/// 链：耳机补偿 EQ（120Hz +2.5dB / 3kHz +2dB / 6kHz +1.5dB）→ 低中高三频段各自压缩(3:1)
///     → 轻谐波激励（干声 0.9 + tanh 软饱和湿声 0.12 并行）→ M/S 立体声拓宽(k=0.25) → 软限幅。
final class AudioDSP {
    static let shared = AudioDSP()
    private init() {}

    func makeMix() -> AVAudioMix? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passRetained(DSPState()).toOpaque(),
            init: dspTapInit,
            finalize: dspTapFinalize,
            prepare: dspTapPrepare,
            unprepare: dspTapUnprepare,
            process: dspTapProcess)
        var tap: MTAudioProcessingTap?
        let st = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        guard st == noErr, let tap else { return nil }
        let input = AVMutableAudioMixInputParameters()
        input.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [input]
        return mix
    }
}

private struct Biquad {
    var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    var z1: Float = 0, z2: Float = 0
    mutating func run(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
    mutating func setLowShelf(_ fs: Float, _ f: Float, _ gainDB: Float) {
        let A = Float(pow(10.0, Double(gainDB) / 40.0)), w = 2 * Float.pi * f / fs, cs = cos(w), sn = sin(w)
        let alpha = sn / 2 * sqrt((A + 1 / A) * (1 / 0.9 - 1) + 2), t = 2 * sqrt(A) * alpha
        let a0 = (A + 1) + (A - 1) * cs + t
        b0 = A * ((A + 1) - (A - 1) * cs + t) / a0
        b1 = 2 * A * ((A - 1) - (A + 1) * cs) / a0
        b2 = A * ((A + 1) - (A - 1) * cs - t) / a0
        a1 = -2 * ((A - 1) + (A + 1) * cs) / a0
        a2 = ((A + 1) + (A - 1) * cs - t) / a0
    }
    mutating func setHighShelf(_ fs: Float, _ f: Float, _ gainDB: Float) {
        let A = Float(pow(10.0, Double(gainDB) / 40.0)), w = 2 * Float.pi * f / fs, cs = cos(w), sn = sin(w)
        let alpha = sn / 2 * sqrt((A + 1 / A) * (1 / 0.9 - 1) + 2), t = 2 * sqrt(A) * alpha
        let a0 = (A + 1) - (A - 1) * cs + t
        b0 = A * ((A + 1) + (A - 1) * cs + t) / a0
        b1 = -2 * A * ((A - 1) + (A + 1) * cs) / a0
        b2 = A * ((A + 1) + (A - 1) * cs - t) / a0
        a1 = 2 * ((A - 1) - (A + 1) * cs) / a0
        a2 = ((A + 1) - (A - 1) * cs - t) / a0
    }
    mutating func setPeaking(_ fs: Float, _ f: Float, _ q: Float, _ gainDB: Float) {
        let A = Float(pow(10.0, Double(gainDB) / 40.0)), w = 2 * Float.pi * f / fs, cs = cos(w), sn = sin(w)
        let alpha = sn / (2 * q)
        let a0 = 1 + alpha / A
        b0 = (1 + alpha * A) / a0
        b1 = -2 * cs / a0
        b2 = (1 - alpha * A) / a0
        a1 = -2 * cs / a0
        a2 = (1 - alpha / A) / a0
    }
}

private final class DSPState {
    var sr: Float = 44100
    var ch: Int = 2
    var eqL = Biquad(), eqP = Biquad(), eqH = Biquad()
    var eqL2 = Biquad(), eqP2 = Biquad(), eqH2 = Biquad()
    // 三频段：低通/高通一阶状态 + 各自包络
    var lpL: [Float] = [0, 0], lpM: [Float] = [0, 0], hpL: [Float] = [0, 0]
    var envL: [Float] = [0, 0], envM: [Float] = [0, 0], envH: [Float] = [0, 0]
}

private let dspTapInit: MTAudioProcessingTapInitCallback = { _, clientInfo, storageOut in
    storageOut.pointee = clientInfo
}
private let dspTapFinalize: MTAudioProcessingTapFinalizeCallback = { tap in
    if let p = MTAudioProcessingTapGetStorage(tap) { Unmanaged<DSPState>.fromOpaque(p).release() }
}
private let dspTapPrepare: MTAudioProcessingTapPrepareCallback = { tap, _, fmt in
    guard let p = MTAudioProcessingTapGetStorage(tap) else { return }
    let s = Unmanaged<DSPState>.fromOpaque(p).takeUnretainedValue()
    let rate = Float(fmt.pointee.mSampleRate)
    s.sr = rate > 1000 ? rate : 44100
    s.ch = Int(fmt.pointee.mChannelsPerFrame)
    s.eqL.setLowShelf(s.sr, 120, 2.5); s.eqP.setPeaking(s.sr, 3000, 1.0, 2.0); s.eqH.setHighShelf(s.sr, 6000, 1.5)
    s.eqL2.setLowShelf(s.sr, 120, 2.5); s.eqP2.setPeaking(s.sr, 3000, 1.0, 2.0); s.eqH2.setHighShelf(s.sr, 6000, 1.5)
}
private let dspTapUnprepare: MTAudioProcessingTapUnprepareCallback = { _ in }

private let dspTapProcess: MTAudioProcessingTapProcessCallback = { tap, frames, _, bufList, framesOut, flagsOut in
    let status = MTAudioProcessingTapGetSourceAudio(tap, frames, bufList, flagsOut, nil, framesOut)
    guard status == noErr, frames > 0, let p = MTAudioProcessingTapGetStorage(tap) else { return }
    let s = Unmanaged<DSPState>.fromOpaque(p).takeUnretainedValue()
    let abl = UnsafeMutableAudioBufferListPointer(bufList)
    if abl.count == 0 { return }
    let n = Int(frames)
    let sr = s.sr
    let aLP = 1 - exp(-2 * Float.pi * 200 / sr)
    let aLM = 1 - exp(-2 * Float.pi * 4000 / sr)
    let aHP = 1 - exp(-2 * Float.pi * 4000 / sr)
    let aAtt = 1 - exp(-1 / (0.005 * sr))
    let aRel = 1 - exp(-1 / (0.18 * sr))
    let satK: Float = 1.6
    let satNorm = tanh(satK)
    let planar = abl.count >= 2
    let leftBuf = abl[0]
    let rightBuf = planar ? abl[1] : abl[0]
    guard let lData = leftBuf.mData?.assumingMemoryBound(to: Float.self),
          let rData = rightBuf.mData?.assumingMemoryBound(to: Float.self) else { return }
    let total = Int(leftBuf.mDataByteSize) / MemoryLayout<Float>.size
    let limit = planar ? min(n, total) : min(n * 2, total)
    let stride = planar ? 1 : 2

    @inline(__always) func comp(_ v: Float, _ e: inout Float) -> Float {
        let av = abs(v)
        e += (av > e ? aAtt : aRel) * (av - e)
        if e <= 0.125 { return v }
        return v * powf(e / 0.125, 1.0 / 3.0 - 1.0)
    }

    var idx = 0
    while idx < limit {
        let xl = lData[idx]
        let xr = planar ? rData[idx] : (idx + 1 < total ? rData[idx + 1] : xl)
        // ① 耳机补偿 EQ
        let l = s.eqH.run(s.eqP.run(s.eqL.run(xl)))
        let r = s.eqH2.run(s.eqP2.run(s.eqL2.run(xr)))
        // ② 三频段动态压缩（低<200Hz / 中 200~4k / 高>4k，3:1）
        s.lpL[0] += aLP * (l - s.lpL[0])
        let lowL = s.lpL[0]
        s.lpM[0] += aLM * (l - s.lpM[0])
        let midL = s.lpM[0] - lowL
        let highL = l - s.lpM[0]
        s.hpL[0] += aHP * (highL - s.hpL[0])
        let hiL = highL - s.hpL[0]
        let cl = comp(lowL, &s.envL[0]) + comp(midL, &s.envM[0]) + comp(hiL, &s.envH[0])
        s.lpL[1] += aLP * (r - s.lpL[1])
        let lowR = s.lpL[1]
        s.lpM[1] += aLM * (r - s.lpM[1])
        let midR = s.lpM[1] - lowR
        let highR = r - s.lpM[1]
        s.hpL[1] += aHP * (highR - s.hpL[1])
        let hiR = highR - s.hpL[1]
        let cr = comp(lowR, &s.envL[1]) + comp(midR, &s.envM[1]) + comp(hiR, &s.envH[1])
        // ③ 轻谐波激励（干声 0.9 + 软饱和湿声 0.12）
        let wl = 0.9 * cl + 0.12 * tanh(satK * cl) / satNorm
        let wr = 0.9 * cr + 0.12 * tanh(satK * cr) / satNorm
        // ④ M/S 立体声拓宽（k=0.25）
        let k: Float = 0.25
        var ol = (1 + k) * wl - k * wr
        var or = k * wl + (1 - k) * wr
        // 软限幅
        ol = tanh(ol * 1.05) / 1.05
        or = tanh(or * 1.05) / 1.05
        lData[idx] = ol
        if planar { rData[idx] = or } else if idx + 1 < total { rData[idx + 1] = or }
        idx += stride
        if !planar { idx += 0 }
    }
}
