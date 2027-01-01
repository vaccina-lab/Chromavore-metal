import Foundation
import UIKit
import WebKit
import AVFoundation
import PhotosUI
import Photos
import CoreHaptics
import Accelerate
import CoreImage
import UniformTypeIdentifiers

/// Native media services for the web studio (Option 2). The web layer remains the renderer;
/// this supplies OS-level capture/import/export that WKWebView cannot do reliably:
/// PHPicker import, AVCaptureSession camera frames (torch/zoom/facing), AVAudioEngine FFT +
/// haptics, and AVAssetWriter H.264 export used only when web MediaRecorder is unavailable.
/// Files handed to the web are served by LocalServer under /native/.
final class NativeMedia: NSObject, PHPickerViewControllerDelegate, AVCaptureVideoDataOutputSampleBufferDelegate {
    weak var model: AppModel?
    var nativeRoot: URL { model?.server.nativeRoot ?? FileManager.default.temporaryDirectory }

    private let work = DispatchQueue(label: "chromavore.native.media")
    private let ci = CIContext(options: [.useSoftwareRenderer: false])

    // MARK: JS push
    private func js(_ code: String) {
        DispatchQueue.main.async { [weak self] in
            self?.model?.webView?.evaluateJavaScript(code, completionHandler: nil)
        }
    }
    private func post(_ fn: String, _ obj: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: obj),
              let s = String(data: d, encoding: .utf8) else { return }
        js("window.__cvNative && window.__cvNative.\(fn)(\(s));")
    }

    // MARK: Picker
    func pick(asLayer: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            var cfg = PHPickerConfiguration(photoLibrary: .shared())
            cfg.filter = .any(of: [.images, .videos])
            cfg.selectionLimit = 0
            cfg.preferredAssetRepresentationMode = .current
            let picker = PHPickerViewController(configuration: cfg)
            picker.delegate = self
            picker.modalPresentationStyle = .formSheet
            self.present(picker)
            self.pickAsLayer = asLayer
        }
    }
    private var pickAsLayer = false

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        let asLayer = pickAsLayer
        work.async { [weak self] in
            guard let self = self else { return }
            var items: [[String: Any]] = []
            let group = DispatchGroup()
            for r in results {
                let p = r.itemProvider
                group.enter()
                if p.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                    p.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, _ in
                        defer { group.leave() }
                        guard let url = url else { return }
                        let name = "clip-" + UUID().uuidString.prefix(8) + ".mp4"
                        let dst = self.nativeRoot.appendingPathComponent(name)
                        try? FileManager.default.removeItem(at: dst)
                        do {
                            try FileManager.default.copyItem(at: url, to: dst)
                            items.append(["name": url.lastPathComponent, "kind": "video", "url": "/native/" + name])
                        } catch {}
                    }
                } else if p.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    let type = p.registeredTypeIdentifiers.first(where: {
                        $0 == UTType.gif.identifier || $0 == UTType.png.identifier || $0 == UTType.jpeg.identifier
                    }) ?? UTType.image.identifier
                    p.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
                        defer { group.leave() }
                        guard let data = data else { return }
                        let mime = type == UTType.gif.identifier ? "image/gif" : (type == UTType.png.identifier ? "image/png" : "image/jpeg")
                        let ext = type == UTType.gif.identifier ? "gif" : (type == UTType.png.identifier ? "png" : "jpg")
                        items.append(["name": "pick-" + UUID().uuidString.prefix(8) + "." + ext,
                                      "kind": type == UTType.gif.identifier ? "gif" : "image",
                                      "dataURL": "data:" + mime + ";base64," + data.base64EncodedString()])
                    }
                } else {
                    group.leave()
                }
            }
            group.notify(queue: self.work) {
                self.post("onPick", ["items": items, "asLayer": asLayer])
            }
        }
    }

    /// Web could not decode the picked representation (e.g. HEIC): re-encode via UIImage to JPEG.
    func reencode(dataURL: String, name: String, asLayer: Bool) {
        work.async { [weak self] in
            guard let self = self, let comma = dataURL.firstIndex(of: ","),
                  let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...])),
                  let img = UIImage(data: data),
                  let jpeg = img.jpegData(compressionQuality: 0.92) else {
                self?.post("onPickError", ["msg": "decode failed"]); return
            }
            self.post("onPick", ["items": [["name": name, "kind": "image", "retry": true,
                                           "dataURL": "data:image/jpeg;base64," + jpeg.base64EncodedString()]],
                                 "asLayer": asLayer])
        }
    }

    private func present(_ vc: UIViewController) {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let root = scene.windows.first?.rootViewController else { return }
        var top = root
        while let p = top.presentedViewController { top = p }
        top.present(vc, animated: true)
    }

    // MARK: Camera
    private var session: AVCaptureSession?
    private var camDevice: AVCaptureDevice?
    private var lastFrame: TimeInterval = 0
    private var camFacing = "environment"

    func camStart(facing: String) {
        camFacing = facing
        work.async { [weak self] in
            guard let self = self else { return }
            self.teardownCam()
            let s = AVCaptureSession()
            s.sessionPreset = .hd1280x720
            guard let dev = self.device(for: facing),
                  let input = try? AVCaptureDeviceInput(device: dev) else {
                self.post("onCamState", ["on": false, "error": "no camera"])
                return
            }
            if s.canAddInput(input) { s.addInput(input) }
            let out = AVCaptureVideoDataOutput()
            out.alwaysDiscardsLateVideoFrames = true
            out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            out.setSampleBufferDelegate(self, queue: self.work)
            if s.canAddOutput(out) { s.addOutput(out) }
            self.session = s
            self.camDevice = dev
            s.startRunning()
            let zoomMax = min(Double(dev.activeFormat.videoMaxZoomFactor), 8.0)
            self.post("onCamCaps", ["zoom": ["min": 1.0, "max": zoomMax, "step": 0.1], "torch": dev.hasTorch])
            self.post("onCamState", ["on": true])
        }
    }

    func camStop() {
        work.async { [weak self] in
            self?.teardownCam()
            self?.post("onCamState", ["on": false])
        }
    }

    private func teardownCam() {
        session?.stopRunning()
        session = nil
        camDevice = nil
    }

    private func device(for facing: String) -> AVCaptureDevice? {
        let pos: AVCaptureDevice.Position = facing == "user" ? .front : .back
        if let d = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: pos) { return d }
        return AVCaptureDevice.default(for: .video)
    }

    func camConfig(zoom: Double?, torch: Bool?, facing: String?) {
        if let facing = facing, facing != camFacing { camStart(facing: facing); return }
        work.async { [weak self] in
            guard let dev = self?.camDevice else { return }
            do {
                try dev.lockForConfiguration()
                if let z = zoom { dev.videoZoomFactor = CGFloat(min(max(z, 1.0), Double(dev.activeFormat.videoMaxZoomFactor))) }
                if let t = torch, dev.hasTorch { dev.torchMode = t ? .on : .off }
                dev.unlockForConfiguration()
            } catch {}
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = Date().timeIntervalSince1970
        guard now - lastFrame >= 1.0 / 30.0 else { return }
        lastFrame = now
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let img = CIImage(cvPixelBuffer: pb)
        guard let cg = ci.createCGImage(img, from: img.extent),
              let data = UIImage(cgImage: cg).jpegData(compressionQuality: 0.7) else { return }
        try? data.write(to: nativeRoot.appendingPathComponent("cam.jpg"), options: .atomic)
    }

    // MARK: Audio (FFT + haptics)
    private let engine = AVAudioEngine()
    private var fftSetup: FFTSetup?
    private var hapticEngine: CHHapticEngine?
    private var hapticPlayer: CHHapticAdvancedPatternPlayer?
    private var lastAudio: TimeInterval = 0
    private var audioOn = false

    func audioStart() {
        work.async { [weak self] in
            guard let self = self, !self.audioOn else { return }
            let input = self.engine.inputNode
            let fmt = input.outputFormat(forBus: 0)
            guard fmt.sampleRate > 0 else { self.post("onAudioError", ["msg": "no mic"]); return }
            let n = 1024
            self.fftSetup = vDSP_create_fftsetup(vDSP_Length(log2(Double(n))), FFTRadix(kFFTRadix2))
            input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(n), format: fmt) { [weak self] buf, _ in
                self?.audioTap(buf)
            }
            do { try self.engine.start(); self.audioOn = true } catch {
                input.removeTap(onBus: 0)
                self.post("onAudioError", ["msg": "engine start failed"])
                return
            }
            self.startHaptics()
            self.post("onAudioState", ["on": true])
        }
    }

    func audioStop() {
        work.async { [weak self] in
            guard let self = self, self.audioOn else { return }
            self.audioOn = false
            self.engine.inputNode.removeTap(onBus: 0)
            self.engine.stop()
            if let s = self.fftSetup { vDSP_destroy_fftsetup(s); self.fftSetup = nil }
            try? self.hapticEngine?.stop()
            self.hapticPlayer = nil
            self.post("onAudioState", ["on": false])
        }
    }

    private func audioTap(_ buf: AVAudioPCMBuffer) {
        guard audioOn, let setup = fftSetup, let ch = buf.floatChannelData?[0] else { return }
        if recWriting, let af = recAudioFile {
            work.async { try? af.write(from: buf) }
        }
        let n = 1024
        guard Int(buf.frameLength) >= n else { return }
        let half = n / 2
        var real = [Float](repeating: 0, count: half)
        var imag = [Float](repeating: 0, count: half)
        for i in 0..<half { real[i] = ch[2 * i]; imag[i] = ch[2 * i + 1] }
        var mags = [Float](repeating: 0, count: half)
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                vDSP_fft_zrip(setup, &split, 1, vDSP_Length(log2(Double(n))), FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(half))
            }
        }
        var bins = [Int](repeating: 0, count: half)
        var sum: Float = 0
        for i in 0..<half {
            let db = 10 * log10(mags[i] + 1e-9)
            let v = max(0, min(255, (db + 90) / 90 * 255))
            bins[i] = Int(v)
            sum += v
        }
        let level = Double(sum / Float(half) / 255)
        let now = Date().timeIntervalSince1970
        guard now - lastAudio >= 1.0 / 30.0 else { return }
        lastAudio = now
        post("onAudio", ["level": level, "bins": bins])
        if let player = hapticPlayer {
            let p = CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: Float(min(1, level * 1.6)), relativeTime: 0)
            try? player.sendParameters([p], atTime: 0)
        }
    }

    private func startHaptics() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            let e = try CHHapticEngine()
            try e.start()
            let ev = CHHapticEvent(eventType: .hapticContinuous,
                                   parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.4),
                                                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.3)],
                                   relativeTime: 0, duration: 3600)
            let pattern = try CHHapticPattern(events: [ev], parameters: [])
            let player = try e.makeAdvancedPlayer(with: pattern)
            try player.start(atTime: 0)
            hapticEngine = e
            hapticPlayer = player
        } catch { hapticEngine = nil; hapticPlayer = nil }
    }

    // MARK: Export (AVAssetWriter H.264 + mic audio mux) — used only when web MediaRecorder is unavailable
    private var writer: AVAssetWriter?
    private var recVideoInput: AVAssetWriterInput?
    private var recAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var recFrameIndex: Int64 = 0
    private var recFps: Int32 = 30
    private var recWriting = false
    private var recURL: URL?
    private var recAudioFile: AVAudioFile?
    private var recAudioURL: URL?

    func recStart(w: Int, h: Int, fps: Int, aud: Bool, bitrate: Int) {
        work.async { [weak self] in
            guard let self = self, !self.recWriting else { return }
            let stem = "rec-" + UUID().uuidString.prefix(8)
            let url = self.nativeRoot.appendingPathComponent(stem + "-v.mp4")
            try? FileManager.default.removeItem(at: url)
            guard let wr = try? AVAssetWriter(outputURL: url, fileType: .mp4) else {
                self.post("onRecError", ["msg": "writer init failed"]); return
            }
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: w, AVVideoHeightKey: h,
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: bitrate,
                                                 AVVideoMaxKeyFrameIntervalKey: fps * 2]
            ]
            let vi = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            vi.expectsMediaDataInRealTime = true
            let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                       kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h]
            let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vi, sourcePixelBufferAttributes: attrs)
            guard wr.canAdd(vi) else { self.post("onRecError", ["msg": "cannot add video input"]); return }
            wr.add(vi)
            if aud {
                let aurl = self.nativeRoot.appendingPathComponent(stem + "-a.caf")
                let fmt = self.engine.inputNode.outputFormat(forBus: 0)
                if fmt.sampleRate > 0, let af = try? AVAudioFile(forWriting: aurl, settings: fmt.settings) {
                    self.recAudioFile = af; self.recAudioURL = aurl
                }
            }
            guard wr.startWriting() else { self.post("onRecError", ["msg": "startWriting failed"]); return }
            wr.startSession(atSourceTime: .zero)
            self.writer = wr; self.recVideoInput = vi; self.recAdaptor = ad
            self.recFrameIndex = 0; self.recFps = Int32(max(1, fps))
            self.recURL = url; self.recWriting = true
            self.post("onRecState", ["on": true])
        }
    }

    func recFrame(dataURL: String) {
        guard recWriting, let comma = dataURL.firstIndex(of: ","),
              let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...])),
              let cg = UIImage(data: data)?.cgImage else { return }
        work.async { [weak self] in
            guard let self = self, self.recWriting,
                  let vi = self.recVideoInput, let ad = self.recAdaptor,
                  vi.isReadyForMoreMediaData,
                  let pool = ad.pixelBufferPool else { return }
            var pbOut: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pbOut) == kCVReturnSuccess,
                  let pb = pbOut else { return }
            CVPixelBufferLockBaseAddress(pb, [])
            if let base = CVPixelBufferGetBaseAddress(pb) {
                let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
                let bpr = CVPixelBufferGetBytesPerRow(pb)
                if let ctx = CGContext(data: base, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bpr,
                                       space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
                }
            }
            CVPixelBufferUnlockBaseAddress(pb, [])
            let t = CMTime(value: self.recFrameIndex, timescale: self.recFps)
            if ad.append(pb, withPresentationTime: t) { self.recFrameIndex += 1 }
        }
    }

    func recStop() {
        work.async { [weak self] in
            guard let self = self, self.recWriting, let wr = self.writer else { return }
            self.recWriting = false
            self.recVideoInput?.markAsFinished()
            self.recAudioFile = nil
            let aurl = self.recAudioURL; self.recAudioURL = nil
            let url = self.recURL
            wr.finishWriting { [weak self] in
                guard let self = self, let url = url else { return }
                if let aurl = aurl, FileManager.default.fileExists(atPath: aurl.path) {
                    self.mux(video: url, audio: aurl)
                } else {
                    self.finalize(url)
                }
            }
        }
    }

    private func mux(video: URL, audio: URL) {
        let comp = AVMutableComposition()
        let va = AVURLAsset(url: video), aa = AVURLAsset(url: audio)
        guard let vt = va.tracks(withMediaType: .video).first,
              let at = aa.tracks(withMediaType: .audio).first,
              let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            finalize(video); return
        }
        let dur = CMTimeMinimum(va.duration, aa.duration)
        do {
            try cv.insertTimeRange(CMTimeRange(start: .zero, duration: dur), of: vt, at: .zero)
            try ca.insertTimeRange(CMTimeRange(start: .zero, duration: dur), of: at, at: .zero)
        } catch { finalize(video); return }
        let out = nativeRoot.appendingPathComponent("rec-" + UUID().uuidString.prefix(8) + ".mp4")
        guard let ex = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
            finalize(video); return
        }
        ex.outputURL = out; ex.outputFileType = .mp4
        ex.exportAsynchronously { [weak self] in
            guard let self = self else { return }
            if ex.status == .completed {
                try? FileManager.default.removeItem(at: video)
                try? FileManager.default.removeItem(at: audio)
                self.finalize(out)
            } else {
                self.finalize(video)
            }
        }
    }

    private func finalize(_ url: URL) {
        let name = url.lastPathComponent
        let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int) ?? 0
        PHPhotoLibrary.shared().performChanges({
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }, completionHandler: { _, _ in })
        post("onRecDone", ["name": name, "url": "/native/" + name, "size": size, "saved": true])
        writer = nil; recVideoInput = nil; recAdaptor = nil
    }
}
