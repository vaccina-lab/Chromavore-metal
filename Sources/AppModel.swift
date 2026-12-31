import SwiftUI
import WebKit

/// Hosts the bundled CHROMAVORE web studio (Resources/www) from a loopback secure context
/// so camera/microphone getUserMedia works, and exposes the native share/save bridge.
/// The web app is the complete renderer (all engines, motion, layers, FX); the legacy
/// Metal overlay sources are retained in-tree but no longer drive the display.
final class AppModel: ObservableObject {
    let server: LocalServer
    let native = NativeMedia()
    weak var webView: WKWebView?

    init() {
        let root = (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appendingPathComponent("www")
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let nroot = docs.appendingPathComponent("native-media")
        try? FileManager.default.createDirectory(at: nroot, withIntermediateDirectories: true)
        server = LocalServer(root: root, nativeRoot: nroot)
        try? server.start()
        native.model = self
    }
}