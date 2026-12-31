import WebKit
import UIKit

final class WebBridge: NSObject, WKScriptMessageHandler {
    weak var model: AppModel?
    weak var webView: WKWebView?
    init(model: AppModel) { self.model = model }

    static let shim = """
    (function(){
      function post(m){try{window.webkit.messageHandlers.bridge.postMessage(m);}catch(e){}}
      function rect(){var c=document.getElementById('out'); if(c){var r=c.getBoundingClientRect(); post({type:'rect',x:r.x,y:r.y,w:r.width,h:r.height});}}
      document.addEventListener('DOMContentLoaded',function(){var c=document.getElementById('out'); if(c)c.style.visibility='hidden'; rect(); setInterval(rect,500);});
      window.addEventListener('load',function(){ try{ window.render=function(){}; }catch(e){} rect(); });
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
