import WebKit
import UIKit

final class WebBridge: NSObject, WKScriptMessageHandler {
    weak var model: AppModel?
    weak var webView: WKWebView?
    init(model: AppModel) { self.model = model }

    // Keep the web render RUNNING so #out tracks the source aspect ratio (canvas rect drives the
    // native MTKView geometry). Only hide the web canvas visually; Metal overlays at that rect.
    // (No-opping render froze #out at its default landscape size and stretched portrait sources.)
    static let shim = """
    (function(){
      function post(m){try{window.webkit.messageHandlers.bridge.postMessage(m);}catch(e){}}
      function rect(){var c=document.getElementById('out'); if(c){var r=c.getBoundingClientRect(); post({type:'rect',x:r.x,y:r.y,w:r.width,h:r.height});}}
      document.addEventListener('DOMContentLoaded',function(){var c=document.getElementById('out'); if(c)c.style.visibility='hidden'; rect(); setInterval(rect,300);});
      window.addEventListener('load',rect);
      window.addEventListener('resize',rect);
    })();
    """

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "bridge", let body = message.body as? [String: Any],
              body["type"] as? String == "rect" else { return }
        let x = CGFloat(body["x"] as? Double ?? 0)
        let y = CGFloat(body["y"] as? Double ?? 0)
        let w = CGFloat(body["w"] as? Double ?? 0)
        let h = CGFloat(body["h"] as? Double ?? 0)
        DispatchQueue.main.async { [weak self] in
            self?.model?.canvasRect = CGRect(x: x, y: y, width: w, height: h)
        }
    }
}
