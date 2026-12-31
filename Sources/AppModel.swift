import SwiftUI
import WebKit

/// Hosts the full web app (all engines/motion/layers/FX/export) over a localhost secure
/// context. The web render is the source of truth; native adds camera/share/never-sleep.
final class AppModel: ObservableObject {
    let server: LocalServer
    weak var webView: WKWebView?

    init() {
        let root = (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appendingPathComponent("www")
        server = LocalServer(root: root)
        try? server.start()
    }
}
