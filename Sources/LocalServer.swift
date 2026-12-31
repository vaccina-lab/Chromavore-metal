import Foundation
import Network

/// Minimal loopback-only HTTP server so the bundled app loads from http://127.0.0.1,
/// which WebKit treats as a secure context (required for camera/microphone access).
final class LocalServer {
    private(set) var port: UInt16 = 0
    private let root: URL
    let nativeRoot: URL
    private let queue = DispatchQueue(label: "chromavore.localserver")
    private var listener: NWListener?

    init(root: URL, nativeRoot: URL) { self.root = root; self.nativeRoot = nativeRoot }

    func start() throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let l = try NWListener(using: params)
        l.newConnectionHandler = { [weak self] conn in self?.handle(conn) }
        l.stateUpdateHandler = { [weak self] state in
            if case .ready = state, let p = l.port { self?.port = p.rawValue }
        }
        l.start(queue: queue)
        listener = l
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        receive(conn, buffer: Data())
    }

    private func receive(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self else { conn.cancel(); return }
            var buf = buffer
            if let d = data { buf.append(d) }
            if let end = buf.range(of: Data("\r\n\r\n".utf8)) {
                let header = String(data: buf[..<end.lowerBound], encoding: .utf8) ?? ""
                let first = header.components(separatedBy: "\r\n").first ?? ""
                let parts = first.split(separator: " ")
                var path = parts.count > 1 ? String(parts[1]) : "/"
                if let q = path.firstIndex(of: "?") { path = String(path[..<q]) }
                if path == "/" { path = "/index.html" }
                let safe = path.replacingOccurrences(of: "..", with: "")
                if safe.hasPrefix("/native/") {
                    self.respond(conn, fileURL: self.nativeRoot.appendingPathComponent(String(safe.dropFirst(8))), noStore: true)
                } else {
                    self.respond(conn, fileURL: self.root.appendingPathComponent(safe))
                }
            } else if isComplete || error != nil {
                conn.cancel()
            } else {
                self.receive(conn, buffer: buf)
            }
        }
    }

    private func respond(_ conn: NWConnection, fileURL: URL, noStore: Bool = false) {
        var body = Data()
        var status = "200 OK"
        var ctype = "application/octet-stream"
        if let data = try? Data(contentsOf: fileURL) {
            body = data
            switch fileURL.pathExtension.lowercased() {
            case "html": ctype = "text/html; charset=utf-8"
            case "js": ctype = "text/javascript"
            case "css": ctype = "text/css"
            case "png": ctype = "image/png"
            case "jpg", "jpeg": ctype = "image/jpeg"
            case "gif": ctype = "image/gif"
            case "webp": ctype = "image/webp"
            case "mp4": ctype = "video/mp4"
            case "json": ctype = "application/json"
            default: break
            }
        } else {
            status = "404 Not Found"; body = Data("not found".utf8); ctype = "text/plain"
        }
        let cache = noStore ? "Cache-Control: no-store\r\n" : ""
        let head = "HTTP/1.1 \(status)\r\nContent-Type: \(ctype)\r\nContent-Length: \(body.count)\r\nConnection: close\r\nAccess-Control-Allow-Origin: *\r\n" + cache + "\r\n"
        var out = Data(head.utf8)
        out.append(body)
        conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
    }
}
