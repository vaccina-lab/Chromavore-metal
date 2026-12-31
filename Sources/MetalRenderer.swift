import MetalKit
import UIKit
import CoreVideo

final class MetalRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    let queue: MTLCommandQueue
    private var pipeline: MTLComputePipelineState
    private var upscalePipeline: MTLComputePipelineState
    private var paletteBuf: MTLBuffer
    private var bayerBuf: MTLBuffer
    private var noiseTex: MTLTexture
    private var defaultTex: MTLTexture
    private var imageTex: MTLTexture?
    private var imagePixels: [UInt8]?
    private var imageW = 0, imageH = 0
    private var textureCache: CVMetalTextureCache?
    weak var view: MTKView?
    var exporter: Exporter?

    var engine = 0
    var cell = 3
    var strength: Float = 0.62
    var scale: Float = 1
    var swirl: Float = 0, ripple: Float = 0, wave: Float = 0
    var zoom: Float = 0, spin: Float = 0, pan: Float = 0, shake: Float = 0, skew: Float = 0
    var serp = true
    var cameraEnabled = false
    var cameraPixelBuffer: CVPixelBuffer?
    private var palette: [SIMD4<Float>] = [SIMD4<Float>(0,0,0,1), SIMD4<Float>(1,1,1,1)]
    private var paletteKey = ""

    override init() {
        device = MTLCreateSystemDefaultDevice()!
        queue = device.makeCommandQueue()!
        let lib = device.makeDefaultLibrary()!
        pipeline = try! device.makeComputePipelineState(function: lib.makeFunction(name: "ditherKernel")!)
        upscalePipeline = try! device.makeComputePipelineState(function: lib.makeFunction(name: "upscaleKernel")!)
        paletteBuf = device.makeBuffer(length: 32 * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared)!
        var b = [Float](repeating: 0, count: 64)
        func bay(_ n: Int) -> [[Int]] {
            if n == 1 { return [[0]] }
            let h = bay(n/2); let U = [[0,2],[3,1]]
            var m = [[Int]](repeating: [Int](repeating: 0, count: n), count: n)
            for y in 0..<n { for x in 0..<n { m[y][x] = 4*h[y%(n/2)][x%(n/2)] + U[y%2][x%2] } }
            return m
        }
        let m8 = bay(8)
        for y in 0..<8 { for x in 0..<8 { b[y*8+x] = Float(m8[y][x]) } }
        bayerBuf = device.makeBuffer(bytes: b, length: 64*4, options: .storageModeShared)!
        noiseTex = MetalRenderer.makeNoise(device: device)
        defaultTex = MetalRenderer.makeDefault(device: device)
        CVMetalTextureCacheCreate(nil, nil, device, nil, &textureCache)
        super.init()
        setPalette([[0,0,0],[255,255,255]])
    }

    func setPalette(_ pal: [[Double]]) {
        let key = pal.map { "\($0[0]),\($0[1]),\($0[2])" }.joined(separator: "|")
        if key == paletteKey { return }
        paletteKey = key
        palette = pal.prefix(32).map { SIMD4<Float>(Float($0[0])/255, Float($0[1])/255, Float($0[2])/255, 1) }
        if palette.isEmpty { palette = [SIMD4<Float>(0,0,0,1), SIMD4<Float>(1,1,1,1)] }
        let ptr = paletteBuf.contents().bindMemory(to: SIMD4<Float>.self, capacity: 32)
        for i in 0..<palette.count { ptr[i] = palette[i] }
    }

    func setImage(_ ui: UIImage) {
        guard let cg = ui.cgImage else { return }
        let w = cg.width, h = cg.height
        var bytes = [UInt8](repeating: 0, count: w*h*4)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        imagePixels = bytes; imageW = w; imageH = h
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        desc.usage = [.shaderRead]
        guard let tex = device.makeTexture(descriptor: desc) else { return }
        tex.replace(region: MTLRegionMake2D(0,0,w,h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w*4)
        imageTex = tex
    }

    private func cameraTexture() -> MTLTexture? {
        guard let pb = cameraPixelBuffer, let cache = textureCache else { return nil }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        var cvTex: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(nil, cache, pb, nil, .bgra8Unorm, w, h, 0, &cvTex) == kCVReturnSuccess, let ct = cvTex else { return nil }
        return CVMetalTextureGetTexture(ct)
    }

    private func sourceTexture() -> MTLTexture {
        if cameraEnabled, let t = cameraTexture() { return t }
        return imageTex ?? defaultTex
    }

    private func nearest(_ r: Float, _ g: Float, _ b: Float) -> (UInt8,UInt8,UInt8) {
        var best: Float = 1e9; var bc = palette[0]
        for p in palette {
            let dr = r/255 - p.x, dg = g/255 - p.y, db = b/255 - p.z
            let d = dr*dr + dg*dg + db*db
            if d < best { best = d; bc = p }
        }
        return (UInt8(bc.x*255), UInt8(bc.y*255), UInt8(bc.z*255))
    }

    private static let kernels: [Int: [(Int,Int,Float)]] = [
        10: [(1,0,7/16),(-1,1,3/16),(0,1,5/16),(1,1,1/16)],
        11: [(1,0,1/8),(2,0,1/8),(-1,1,1/8),(0,1,1/8),(1,1,1/8),(0,2,1/8)],
        12: [(1,0,2/4),(-1,1,1/4),(0,1,1/4)],
        13: [(1,0,4/16),(2,0,3/16),(-2,1,1/16),(-1,1,2/16),(0,1,3/16),(1,1,2/16),(2,1,1/16)],
        14: [(1,0,7/48),(2,0,5/48),(-2,1,3/48),(-1,1,5/48),(0,1,7/48),(1,1,5/48),(2,1,3/48),(-2,2,1/48),(-1,2,3/48),(0,2,5/48),(1,2,3/48),(2,2,1/48)],
        15: [(1,0,8/42),(2,0,4/42),(-2,1,2/42),(-1,1,4/42),(0,1,8/42),(1,1,4/42),(2,1,2/42),(-2,2,1/42),(-1,2,2/42),(0,2,4/42),(1,2,2/42),(2,2,1/42)],
        16: [(1,0,8/32),(2,0,4/32),(-2,1,2/32),(-1,1,4/32),(0,1,8/32),(1,1,4/32),(2,1,2/32)],
        17: [(1,0,0.5),(0,1,0.5)],
        18: [(1,0,1.0)],
        19: [(1,0,7/16),(-1,1,3/16),(0,1,5/16),(1,1,1/16)]
    ]

    private func cpuDiffuse(_ engine: Int, _ gw: Int, _ gh: Int) -> MTLTexture? {
        guard let px = imagePixels, imageW > 0, imageH > 0, let ker = MetalRenderer.kernels[engine] else { return nil }
        let sw = imageW, sh = imageH
        var buf = [Float](repeating: 0, count: gw*gh*3)
        for y in 0..<gh { for x in 0..<gw {
            let sx = min(sw-1, x*sw/gw), sy = min(sh-1, y*sh/gh)
            let i = (sy*sw+sx)*4, o = (y*gw+x)*3
            buf[o] = Float(px[i]); buf[o+1] = Float(px[i+1]); buf[o+2] = Float(px[i+2])
        }}
        var out = [UInt8](repeating: 255, count: gw*gh*4)
        let sc = strength
        let ydiff = (engine == 19)
        for y in 0..<gh {
            let rtl = serp && (y % 2 == 1)
            for xi in 0..<gw {
                let x = rtl ? gw-1-xi : xi
                let p = (y*gw+x)*3
                let r = buf[p], g = buf[p+1], b = buf[p+2]
                let q = nearest(r,g,b)
                let o = (y*gw+x)*4
                out[o] = q.0; out[o+1] = q.1; out[o+2] = q.2
                var er = (r - Float(q.0))*sc, eg = (g - Float(q.1))*sc, eb = (b - Float(q.2))*sc
                if ydiff { let e = (0.299*er + 0.587*eg + 0.114*eb); er = e; eg = e; eb = e }
                for (dx,dy,w) in ker {
                    let nx = x + (rtl ? -dx : dx), ny = y + dy
                    if nx < 0 || nx >= gw || ny < 0 || ny >= gh { continue }
                    let np = (ny*gw+nx)*3
                    buf[np] += er*w; buf[np+1] += eg*w; buf[np+2] += eb*w
                }
            }
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: gw, height: gh, mipmapped: false)
        desc.usage = [.shaderRead]
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        tex.replace(region: MTLRegionMake2D(0,0,gw,gh), mipmapLevel: 0, withBytes: out, bytesPerRow: gw*4)
        return tex
    }

    private func encodeDither(_ cb: MTLCommandBuffer, src: MTLTexture, dst: MTLTexture, time: Float) {
        let enc = cb.makeComputeCommandEncoder()!
        enc.setComputePipelineState(pipeline)
        enc.setTexture(src, index: 0); enc.setTexture(dst, index: 1); enc.setTexture(noiseTex, index: 2)
        enc.setBuffer(paletteBuf, offset: 0, index: 0); enc.setBuffer(bayerBuf, offset: 0, index: 1)
        let gpuEngine = engine <= 9 ? engine : (engine >= 20 ? min(9, engine - 20) : 0)
        var ints: [Int32] = [Int32(gpuEngine), Int32(max(1,cell)), Int32(palette.count), 8]
        let z = 1 + zoom*0.4
        let ang = spin * time * 0.5
        let px = pan * 0.2 * sin(time*0.6), py = pan * 0.2 * cos(time*0.43)
        let sk = skew * 0.3 * sin(time*0.7)
        var floats: [Float] = [strength, scale, swirl, ripple, wave, time,
                               Float(src.width), Float(src.height), Float(dst.width), Float(dst.height),
                               z, ang, px, py, shake, sk, time]
        enc.setBytes(&ints, length: ints.count*4, index: 2)
        enc.setBytes(&floats, length: floats.count*4, index: 3)
        let tg = MTLSize(width: pipeline.threadExecutionWidth, height: max(1, pipeline.maxTotalThreadsPerThreadgroup/pipeline.threadExecutionWidth), depth: 1)
        enc.dispatchThreads(MTLSize(width: dst.width, height: dst.height, depth: 1), threadsPerThreadgroup: tg)
        enc.endEncoding()
    }

    private func encodeUpscale(_ cb: MTLCommandBuffer, src: MTLTexture, dst: MTLTexture) {
        let enc = cb.makeComputeCommandEncoder()!
        enc.setComputePipelineState(upscalePipeline)
        enc.setTexture(src, index: 0); enc.setTexture(dst, index: 1)
        let tg = MTLSize(width: upscalePipeline.threadExecutionWidth, height: max(1, upscalePipeline.maxTotalThreadsPerThreadgroup/upscalePipeline.threadExecutionWidth), depth: 1)
        enc.dispatchThreads(MTLSize(width: dst.width, height: dst.height, depth: 1), threadsPerThreadgroup: tg)
        enc.endEncoding()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable else { return }
        let time = Float(CACurrentMediaTime())
        guard let cb = queue.makeCommandBuffer() else { return }
        let src = sourceTexture()
        if (10...19).contains(engine), let gridTex = cpuDiffuse(engine, max(16, drawable.texture.width/max(1,cell)), max(16, drawable.texture.height/max(1,cell))) {
            encodeUpscale(cb, src: gridTex, dst: drawable.texture)
        } else {
            encodeDither(cb, src: src, dst: drawable.texture, time: time)
        }
        if let ex = exporter, ex.recording, let (pb, tex) = ex.nextBuffer(device: device, cache: textureCache) {
            encodeDither(cb, src: src, dst: tex, time: time)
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
        var bytes = [UInt8](repeating: 0, count: n*n)
        for i in 0..<bytes.count { bytes[i] = UInt8.random(in: 0...255) }
        tex.replace(region: MTLRegionMake2D(0,0,n,n), mipmapLevel: 0, withBytes: bytes, bytesPerRow: n)
        return tex
    }

    static func makeDefault(device: MTLDevice) -> MTLTexture {
        let n = 256
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: n, height: n, mipmapped: false)
        desc.usage = [.shaderRead]
        let tex = device.makeTexture(descriptor: desc)!
        var bytes = [UInt8](repeating: 0, count: n*n*4)
        for y in 0..<n { for x in 0..<n {
            let i = (y*n+x)*4
            bytes[i] = UInt8(x); bytes[i+1] = UInt8(y); bytes[i+2] = UInt8((x+y)/2); bytes[i+3] = 255
        }}
        tex.replace(region: MTLRegionMake2D(0,0,n,n), mipmapLevel: 0, withBytes: bytes, bytesPerRow: n*4)
        return tex
    }
}
