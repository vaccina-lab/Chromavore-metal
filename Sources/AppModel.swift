import SwiftUI
import WebKit

/// Hosts the bundled CHROMAVORE web studio (Resources/www) from a loopback secure context
/// so camera/microphone getUserMedia works, and exposes the native share/save bridge.
/// The web app is the complete renderer (all engines, motion, layers, FX); the legacy
/// Metal overlay sources are retained in-tree but no longer drive the display.
final class AppModel: ObservableObject {
    let server: LocalServer
    weak var webView: WKWebView?

    init() {
        let root = (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appendingPathComponent("www")
        server = LocalServer(root: root)
        try? server.start()
    }
}