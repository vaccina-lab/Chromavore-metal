import WebKit
import UIKit

/// Bridges the web studio's navigator.share()/canShare() (unavailable in WKWebView) to the
/// native share sheet, so "Save Image"/export flows reach Photos, Files, AirDrop, etc.
/// The web canvas stays visible — the web app renders every engine/motion/layer/FX itself.
final class WebBridge: NSObject, WKScriptMessageHandler {
    weak var model: AppModel?
    weak var webView: WKWebView?
    init(model: AppModel) { self.model = model }

    static let shim = """
    (function(){
      function post(m){try{window.webkit.messageHandlers.bridge.postMessage(m);}catch(e){}}
      // WKWebView GPU-backed canvases can return blank pixels from getImageData after a
      // scaled drawImage; force CPU-backed 2D contexts so engine readback is reliable.
      // Display canvases (out/overlay) are never read back — leave them GPU-backed for speed.
      var og=HTMLCanvasElement.prototype.getContext;
      HTMLCanvasElement.prototype.getContext=function(t,o){
        if(t==="2d"){ o=o||{}; if(o.willReadFrequently===undefined && this.id!=="out" && this.id!=="overlay") o.willReadFrequently=true; }
        return og.call(this,t,o);
      };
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
        guard message.name == "bridge", let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }
        switch type {
        case "share": share(body)
        case "pick": model?.native.pick(asLayer: body["asLayer"] as? Bool ?? false)
        case "reencode": model?.native.reencode(dataURL: body["dataURL"] as? String ?? "",
                                                 name: body["name"] as? String ?? "pick.jpg",
                                                 asLayer: body["asLayer"] as? Bool ?? false)
        case "camStart": model?.native.camStart(facing: body["facing"] as? String ?? "environment")
        case "camStop": model?.native.camStop()
        case "camConfig": model?.native.camConfig(zoom: body["zoom"] as? Double, torch: body["torch"] as? Bool, facing: body["facing"] as? String)
        case "audioStart": model?.native.audioStart()
        case "audioStop": model?.native.audioStop()
        case "recStart": model?.native.recStart(w: body["w"] as? Int ?? 1280, h: body["h"] as? Int ?? 720,
                                                fps: body["fps"] as? Int ?? 30, aud: body["aud"] as? Bool ?? false,
                                                bitrate: body["br"] as? Int ?? 12_000_000)
        case "recFrame": if let d = body["dataURL"] as? String { model?.native.recFrame(dataURL: d) }
        case "recStop": model?.native.recStop()
        default: break
        }
    }

    private func share(_ body: [String: Any]) {
        guard let name = body["name"] as? String,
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