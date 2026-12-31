import SwiftUI
import WebKit
import UIKit

final class AppModel: ObservableObject {
    let renderer = MetalRenderer()
    let camera = CameraController()
    let exporter = Exporter()
    let server: LocalServer
    @Published var canvasRect: CGRect = .zero
    weak var webView: WKWebView?
    private var pollTimer: Timer?
    private var lastSrc = ""
    private var lastBaseSig = ""
    private var lastLayerSig = ""

    init() {
        let root = (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appendingPathComponent("www")
        server = LocalServer(root: root)
        try? server.start()
        camera.onFrame = { [weak self] pb in self?.renderer.cameraPixelBuffer = pb }
        renderer.exporter = exporter
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0/30.0, repeats: true) { [weak self] _ in self?.poll() }
    }

    private func poll() {
        guard let wv = webView else { return }
        let js = "(()=>{try{return JSON.stringify({engine:S.algo,cell:S.cell,strength:S.strength,scale:S.scale,swirl:S.swirl/100,ripple:S.ripple/100,wave:S.wave/100,zoom:S.zoom/100,spin:S.spin/100,pan:S.pan/100,shake:S.shake/100,skew:S.skew/100,serp:S.serp,pal:curPal(),src:srcKind,baseSig:base.width+'x'+base.height+srcKind,layerSig:JSON.stringify(layers.map(function(l){return [l.x,l.y,l.s,l.rot,l.op,l.vis];})),hasLayers:layers.length>0});}catch(e){return null}})()"
        wv.evaluateJavaScript(js) { [weak self] res, _ in
            guard let self = self, let s = res as? String, let data = s.data(using: .utf8),
                  let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            self.apply(o)
        }
    }

    private func apply(_ o: [String: Any]) {
        renderer.engine = engineId(o["engine"] as? String ?? "fs")
        renderer.cell = Int(o["cell"] as? Double ?? 3)
        renderer.strength = Float(o["strength"] as? Double ?? 62)/100
        renderer.scale = Float(o["scale"] as? Double ?? 1)
        renderer.swirl = Float(o["swirl"] as? Double ?? 0)
        renderer.ripple = Float(o["ripple"] as? Double ?? 0)
        renderer.wave = Float(o["wave"] as? Double ?? 0)
        renderer.zoom = Float(o["zoom"] as? Double ?? 0)
        renderer.spin = Float(o["spin"] as? Double ?? 0)
        renderer.pan = Float(o["pan"] as? Double ?? 0)
        renderer.shake = Float(o["shake"] as? Double ?? 0)
        renderer.skew = Float(o["skew"] as? Double ?? 0)
        renderer.serp = (o["serp"] as? Bool ?? true)
        if let pal = o["pal"] as? [[Double]] { renderer.setPalette(pal) }
        let src = o["src"] as? String ?? "test"
        let hasLayers = o["hasLayers"] as? Bool ?? false
        let baseSig = o["baseSig"] as? String ?? ""
        let layerSig = o["layerSig"] as? String ?? ""
        if src != lastSrc {
            lastSrc = src
            if src == "camera" { renderer.cameraEnabled = true; camera.start() }
            else { renderer.cameraEnabled = false; camera.stop() }
        }
        if !renderer.cameraEnabled {
            if hasLayers {
                if layerSig != lastLayerSig || baseSig != lastBaseSig {
                    lastLayerSig = layerSig; lastBaseSig = baseSig
                    loadSnapshot("comp")
                }
            } else if baseSig != lastBaseSig {
                lastBaseSig = baseSig
                loadSnapshot("base")
            }
        }
    }

    private func loadSnapshot(_ canvas: String) {
        webView?.evaluateJavaScript("(()=>{try{return " + canvas + ".toDataURL('image/png')}catch(e){return null}})()") { [weak self] res, _ in
            guard let s = res as? String, let comma = s.firstIndex(of: ","),
                  let d = Data(base64Encoded: String(s[s.index(after: comma)...])),
                  let ui = UIImage(data: d) else { return }
            self?.renderer.setImage(ui)
        }
    }

    private func engineId(_ s: String) -> Int {
        switch s {
        case "bayer2","bayer4","bayer8","bayer16": return 1
        case "dotgrid": return 2
        case "weave": return 3
        case "linesh": return 4
        case "linesv": return 5
        case "diag": return 6
        case "checker": return 7
        case "halftone","cmyk": return 8
        case "bluenoise": return 9
        case "fs": return 10
        case "atkinson": return 11
        case "sierra": return 12
        case "sierra2": return 13
        case "jjn": return 14
        case "stucki": return 15
        case "burkes": return 16
        case "twopoint": return 17
        case "simple": return 18
        case "ydiff": return 19
        case "random": return 20
        case "scan": return 21
        case "block": return 22
        case "datarot": return 23
        case "topo": return 24
        case "ramp": return 25
        case "interference": return 26
        case "bitcrush": return 27
        case "hexpat": return 28
        case "warptile": return 29
        case "ghostplane": return 30
        case "wcblock": return 31
        case "wccontour": return 32
        case "wccross": return 33
        case "wcoutline": return 34
        case "wcparallel": return 35
        default: return 0
        }
    }
}
