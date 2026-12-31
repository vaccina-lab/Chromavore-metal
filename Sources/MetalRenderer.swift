import MetalKit
import UIKit
import CoreVideo

final class MetalRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    let queue: MTLCommandQueue
    private var pipeline: MTLComputePipelineState
    private var paletteBuf: MTLBuffer
    private var bayerBuf: MTLBuffer
    private var noiseTex: MTLTexture
    private var defaultTex: MTLTexture
    private var imageTex: MTLTexture?
    private var textureCache: CVMetalTextureCache?
    weak var view: MTKView?
    var exporter: Exporter?

    var engine = 0
    var cell = 3
    var strength: Float = 0.62
    var scale: Float = 1
    var swirl: Float = 0
    var ripple: Float = 0
    var wave: Float = 0
    var cameraEnabled = false
    var cameraPixelBuffer: CVPixelBuffer?
    private var palette: [SIMD4<Float>] = [SIMD4<Float>(0, 0, 0, 1), SIMD4<Float>(1, 1, 1, 1)]
    private var paletteKey = ""

    override init() {
        device = MTLCreateSystemDefaultDevice()!
        queue = device.makeCommandQueue()!
        let lib = device.makeDefaultLibrary()!
        pipeline = try! device.makeComputePipelineState(function: lib.makeFunction(name: "ditherKernel")!)
        paletteBuf = device.makeBuffer(length: 32 * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared)!
        var b = [Float](repeating: 0, count: 64)
        func bay(_ n: Int) -> [[Int]] {
            if n == 1 { return [[0]] }
            let h = bay(n / 2)
            let U = [[0, 2], [3, 1]]
            var m = [[Int]](repeating: [Int](repeating: 0, count: n), count: n)
            for y in 0..<n { for x in 0..<n { m[y][x] = 4 * h[y % (n / 2)][x % (n / 2)] + U[y % 2][x % 2] } }
            return m
        }
        let m8 = bay(8)
        for y in 0..<8 { for x in 0..<8 { b[y * 8 + x] = Float(m8[y][x]) } }
        bayerBuf = device.makeBuffer(bytes: b, length: 64 * 4, options: .storageModeShared)!
        noiseTex = MetalRenderer.makeNoise(device: device)
        defaultTex = MetalRenderer.makeDefault(device: device)
        CVMetalTextureCacheCreate(nil, nil, device, nil, &textureCache)
        super.init()
        setPalette([[0, 0, 0], [255, 255, 255]])
    }

    func setPalette(_ pal: [[Double]]) {
        let key = pal.map { "\($0[0]),\($0[1]),\($0[2])" }.joined(separator: "|")
        if key == paletteKey { return }
        paletteKey = key
        palette = pal.prefix(32).map { SIMD4<Float>(Float($0[0]) / 255, Float($0[1]) / 255, Float($0[2]) / 255, 1) }
        if palette.isEmpty { palette = [SIMD4<Float>(0, 0, 0, 1), SIMD4<Float>(1, 1, 1, 1)] }
        let ptr = paletteBuf.contents().bindMemory(to: SIMD4<Float>.self, capacity: 32)
        for i in 0..<palette.count { ptr[i] = palette[i] }
    }

    func setImage(_ ui: UIImage) {
        guard let cg = ui.cgImage else { return }
        let w = cg.width, h = cg.height
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        desc.usage = [.shaderRead]
        guard let tex = device.makeTexture(descriptor: desc) else { return }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w * 4)
        imageTex = tex
    }

    private func cameraTexture() -> MTLTexture? {
        guard let pb = cameraPixelBuffer, let cache = textureCache else { return nil }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        var cvTex: CVMetalTexture?
        let st = CVMetalTextureCacheCreateTextureFromImage(nil, cache, pb, nil, .bgra8Unorm, w, h, 0, &cvTex)
        guard st == kCVReturnSuccess, let ct = cvTex else { return nil }
        return CVMetalTextureGetTexture(ct)
    }

    private func encode(_ cb: MTLCommandBuffer, src: MTLTexture, dst: MTLTexture, time: Float) {
        let enc = cb.makeComputeCommandEncoder()!
        enc.setComputePipelineState(pipeline)
        enc.setTexture(src, index: 0)
        enc.setTexture(dst, index: 1)
        enc.setTexture(noiseTex, index: 2)
        enc.setBuffer(paletteBuf, offset: 0, index: 0)
        enc.setBuffer(bayerBuf, offset: 0, index: 1)
        var ints: [Int32] = [Int32(engine), Int32(max(1, cell)), Int32(palette.count), 8]
        var floats: [Float] = [strength, scale, swirl, ripple, wave, time,
                               Float(src.width), Float(src.height), Float(dst.width), Float(dst.height)]
        enc.setBytes(&ints, length: ints.count * 4, index: 2)
        enc.setBytes(&floats, length: floats.count * 4, index: 3)
        let tg = MTLSize(width: pipeline.threadExecutionWidth,
                         height: max(1, pipeline.maxTotalThreadsPerThreadgroup / pipeline.threadExecutionWidth), depth: 1)
        enc.dispatchThreads(MTLSize(width: dst.width, height: dst.height, depth: 1), threadsPerThreadgroup: tg)
        enc.endEncoding()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable else { return }
        let src = (cameraEnabled ? cameraTexture() : nil) ?? imageTex ?? defaultTex
        let time = Float(CACurrentMediaTime())
        guard let cb = queue.makeCommandBuffer() else { return }
        encode(cb, src: src, dst: drawable.texture, time: time)
        if let ex = exporter, ex.recording, let (pb, tex) = ex.nextBuffer(device: device, cache: textureCache) {
            encode(cb, src: src, dst: tex, time: time)
            ex.append(pb, time: time)
        }
        cb.present(drawable)
        cb.commit()
    }

    static func makeNoise(device: MTLDevice) -> MTLTexture {
        let n = 64
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: n, height: n, mipmapped: false)
        desc.usage = [.shaderRead]
        let tex = device.makeTexture(descriptor: desc)!
        var bytes = [UInt8](repeating: 0, count: n * n)
        for i in 0..<bytes.count { bytes[i] = UInt8.random(in: 0...255) }
        tex.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: bytes, bytesPerRow: n)
        return tex
    }

    static func makeDefault(device: MTLDevice) -> MTLTexture {
        let n = 256
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: n, height: n, mipmapped: false)
        desc.usage = [.shaderRead]
        let tex = device.makeTexture(descriptor: desc)!
        var bytes = [UInt8](repeating: 0, count: n * n * 4)
        for y in 0..<n { for x in 0..<n {
            let i = (y * n + x) * 4
            bytes[i] = UInt8(x)
            bytes[i + 1] = UInt8(y)
            bytes[i + 2] = UInt8((x + y) / 2)
            bytes[i + 3] = 255
        } }
        tex.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: bytes, bytesPerRow: n * 4)
        return tex
    }
}
