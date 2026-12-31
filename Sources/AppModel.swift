import SwiftUI
import WebKit
import UIKit

final class AppModel: ObservableObject {
    let renderer = MetalRenderer()
    let camera = CameraController()
    let exporter = Exporter()
    @Published var canvasRect: CGRect = .zero
    weak var webView: WKWebView?
    private var pollTimer: Timer?
    private var lastSrc: String = ""

    init() {
        camera.onFrame = { [weak self] pb in self?.renderer.cameraPixelBuffer = pb }
        renderer.exporter = exporter
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.poll()
        }
    }

    private func poll() {
        guard let wv = webView else { return }
        let js = "(()=>{try{return JSON.stringify({engine:S.algo,cell:S.cell,strength:S.strength,scale:S.scale,swirl:S.swirl/100,ripple:S.ripple/100,wave:S.wave/100,pal:curPal(),src:srcKind});}catch(e){return null}})()"
        wv.evaluateJavaScript(js) { [weak self] res, _ in
            guard let self = self, let s = res as? String,
                  let data = s.data(using: .utf8),
                  let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            self.apply(o)
        }
    }

    private func apply(_ o: [String: Any]) {
        let eng = o["engine"] as? String ?? "fs"
        renderer.engine = engineId(eng)
        renderer.cell = Int(o["cell"] as? Double ?? 3)
        renderer.strength = Float(o["strength"] as? Double ?? 62) / 100
        renderer.scale = Float(o["scale"] as? Double ?? 1)
        renderer.swirl = Float(o["swirl"] as? Double ?? 0)
        renderer.ripple = Float(o["ripple"] as? Double ?? 0)
        renderer.wave = Float(o["wave"] as? Double ?? 0)
        if let pal = o["pal"] as? [[Double]] { renderer.setPalette(pal) }
        let src = o["src"] as? String ?? "test"
        if src != lastSrc {
            lastSrc = src
            if src == "camera" {
                renderer.cameraEnabled = true
                camera.start()
            } else {
                renderer.cameraEnabled = false
                camera.stop()
                if src == "image" { loadBaseImage() }
            }
        }
    }

    private func loadBaseImage() {
        webView?.evaluateJavaScript("(()=>{try{return base.toDataURL('image/png')}catch(e){return null}})()") { [weak self] res, _ in
            guard let s = res as? String, let comma = s.firstIndex(of: ","),
                  let d = Data(base64Encoded: String(s[s.index(after: comma)...])),
                  let ui = UIImage(data: d) else { return }
            self?.renderer.setImage(ui)
        }
    }

    private func engineId(_ s: String) -> Int {
        switch s {
        case "bayer2", "bayer4", "bayer8", "bayer16": return 1
        case "dotgrid": return 2
        case "weave": return 3
        case "linesh": return 4
        case "linesv": return 5
        case "diag": return 6
        case "checker": return 7
        case "halftone", "cmyk": return 8
        case "bluenoise": return 9
        default: return 0
        }
    }
}
