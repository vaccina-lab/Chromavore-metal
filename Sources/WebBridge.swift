import WebKit
import UIKit

/// Hides the web canvas (Metal overlays it) but keeps web render RUNNING so controls/comp update;
/// posts canvas rect for Metal geometry; exposes native share/save sheet.
final class WebBridge: NSObject, WKScriptMessageHandler {
    weak var model: AppModel?
    weak var webView: WKWebView?
    init(model: AppModel) { self.model = model }

    static let shim = """
    (function(){
      function post(m){try{window.webkit.messageHandlers.bridge.postMessage(m);}catch(e){}}
      function rect(){var c=document.getElementById('out'); if(c){var r=c.getBoundingClientRect(); post({type:'rect',x:r.x,y:r.y,w:r.width,h:r.height});}}
      document.addEventListener('DOMContentLoaded',function(){var c=document.getElementById('out'); if(c)c.style.visibility='hidden'; rect(); setInterval(rect,300);});
      window.addEventListener('load',rect);
      window.addEventListener('resize',rect);
      if(!navigator.canShare){ navigator.canShare=function(d){ return !!(d&&d.files&&d.files.length); }; }
      if(!navigator.share){ navigator.share=function(d){ return new Promise(function(res,rej){
        if(!d||!d.files||!d.files.length){ rej(new Error('no files')); return; }
        var f=d.files[0], r=new FileReader();
        r.onload=function(){ post({type:'share', name:(f.name||'chromavore'), dataURL:r.result}); res(); };
        r.onerror=function(){ rej(new Error('read failed')); };
        r.readAsDataURL(f);
      }); }; }
    })();
    """

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "bridge", let body = message.body as? [String: Any] else { return }
        if body["type"] as? String == "rect" {
            let x = CGFloat(body["x"] as? Double ?? 0)
            let y = CGFloat(body["y"] as? Double ?? 0)
            let w = CGFloat(body["w"] as? Double ?? 0)
            let h = CGFloat(body["h"] as? Double ?? 0)
            DispatchQueue.main.async { [weak self] in self?.model?.canvasRect = CGRect(x: x, y: y, width: w, height: h) }
            return
        }
        guard body["type"] as? String == "share",
              let name = body["name"] as? String,
              let dataURL = body["dataURL"] as? String,
              let comma = dataURL.firstIndex(of: ","),
              let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...])) else { return }
        let safe = name.replacingOccurrences(of: "/", with: "_")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(safe)
        do { try data.write(to: tmp) } catch { return }
        DispatchQueue.main.async { [weak self] in
            let av = UIActivityViewController(activityItems: [tmp], applicationActivities: nil)
            if let pop = av.popoverPresentationController, let wv = self?.webView {
                pop.sourceView = wv; pop.sourceRect = wv.bounds
            }
            guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
                  let root = scene.windows.first?.rootViewController else { return }
            var top = root
            while let p = top.presentedViewController { top = p }
            top.present(av, animated: true)
        }
    }
}
