import AVFoundation
import MetalKit
import CoreVideo

final class Exporter {
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var pool: CVPixelBufferPool?
    private var t0 = CACurrentMediaTime()
    private(set) var recording = false
    var size = CGSize(width: 1280, height: 720)

    func start() -> Bool {
        guard !recording else { return true }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("chromavore-\(Int(Date().timeIntervalSince1970)).mp4")
        guard let w = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return false }
        let settings: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.h264,
                                       AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height)]
        let inp = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        inp.expectsMediaDataInRealTime = true
        let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                    kCVPixelBufferWidthKey as String: Int(size.width),
                                    kCVPixelBufferHeightKey as String: Int(size.height),
                                    kCVPixelBufferMetalCompatibilityKey as String: true]
        let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: inp, sourcePixelBufferAttributes: attrs)
        guard w.canAdd(inp) else { return false }
        w.add(inp)
        w.startWriting()
        w.startSession(atSourceTime: .zero)
        writer = w; input = inp; adaptor = ad; pool = ad.pixelBufferPool
        t0 = CACurrentMediaTime()
        recording = true
        return true
    }

    func nextBuffer(device: MTLDevice, cache: CVMetalTextureCache?) -> (CVPixelBuffer, MTLTexture)? {
        guard recording, let pool = pool, let cache = cache else { return nil }
        var pb: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb) == kCVReturnSuccess, let buf = pb else { return nil }
        let w = CVPixelBufferGetWidth(buf), h = CVPixelBufferGetHeight(buf)
        var cvTex: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(nil, cache, buf, nil, .bgra8Unorm, w, h, 0, &cvTex) == kCVReturnSuccess,
              let ct = cvTex, let tex = CVMetalTextureGetTexture(ct) else { return nil }
        return (buf, tex)
    }

    func append(_ pb: CVPixelBuffer, time: Float) {
        guard recording, let inp = input, let ad = adaptor, inp.isReadyForMoreMediaData else { return }
        let pts = CMTime(seconds: Double(time - Float(t0)), preferredTimescale: 600)
        ad.append(pb, withPresentationTime: pts)
    }

    func stop() {
        guard recording, let w = writer, let inp = input else { recording = false; return }
        recording = false
        inp.markAsFinished()
        w.finishWriting { }
        writer = nil; input = nil; adaptor = nil; pool = nil
    }
}
