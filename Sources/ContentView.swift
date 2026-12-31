import SwiftUI
import WebKit
import MetalKit

struct ContentView: View {
    @StateObject private var model = AppModel()
    var body: some View {
        ZStack(alignment: .topLeading) {
            WebControlsView(model: model)
                .ignoresSafeArea()
            MetalCanvasView(model: model)
                .frame(width: max(1, model.canvasRect.width), height: max(1, model.canvasRect.height))
                .offset(x: model.canvasRect.minX, y: model.canvasRect.minY)
        }
        .ignoresSafeArea()
    }
}

struct MetalCanvasView: UIViewRepresentable {
    let model: AppModel
    func makeUIView(context: Context) -> MTKView {
        let v = MTKView(frame: .zero, device: model.renderer.device)
        v.delegate = model.renderer
        v.framebufferOnly = false
        v.colorPixelFormat = .bgra8Unorm
        v.preferredFramesPerSecond = 60
        v.isPaused = false
        v.enableSetNeedsDisplay = false
        model.renderer.view = v
        return v
    }
    func updateUIView(_ uiView: MTKView, context: Context) {}
}

struct WebControlsView: UIViewRepresentable {
    let model: AppModel
    func makeCoordinator() -> WebBridge { WebBridge(model: model) }
    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.userContentController.add(context.coordinator, name: "bridge")
        cfg.userContentController.addUserScript(WKUserScript(source: WebBridge.shim, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.isOpaque = false
        wv.backgroundColor = .black
        wv.scrollView.isScrollEnabled = false
        wv.scrollView.bounces = false
        context.coordinator.webView = wv
        model.webView = wv
        if let u = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "www") {
            wv.loadFileURL(u, allowingReadAccessTo: u.deletingLastPathComponent())
        }
        return wv
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
