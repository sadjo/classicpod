#if os(iOS)
import ClassicPodCore
import Foundation
import Network
import os

/// Serveur du transfert Wi-Fi (NWListener) : actif seulement pendant que l'écran « Transfert Wi-Fi » est affiché.
/// Les règles (code, routes, chemins, place) sont dans TransferCore (ClassicPodCore).
final class WifiServer: @unchecked Sendable {
    let core: TransferCore
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "classicpod.transfert")
    private let log = Logger(subsystem: "me.sadjo.classicpod", category: "transfert")
    private(set) var port: UInt16 = 0

    init(core: TransferCore) { self.core = core }

    /// Démarre sur le premier port libre à partir de 8080 ; appelle ready avec le port (ou nil en cas d'échec).
    func start(ready: @escaping @Sendable (UInt16?) -> Void) {
        func attempt(_ p: UInt16) {
            guard p < 8100, let port = NWEndpoint.Port(rawValue: p), let l = try? NWListener(using: .tcp, on: port) else { ready(nil); return }
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            l.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready: self?.port = p; ready(p)
                case .failed:
                    l.cancel()
                    attempt(p + 1)
                default: break
                }
            }
            listener = l
            l.start(queue: queue)
        }
        attempt(8080)
    }

    func stop() { listener?.cancel(); listener = nil }

    // MARK: - Une connexion = une requête

    private func accept(_ c: NWConnection) {
        c.start(queue: queue)
        readHead(c, buffer: Data())
    }

    private func readHead(_ c: NWConnection, buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, done, error in
            guard let self else { return }
            var buf = buffer
            if let data { buf += data }
            if let end = HTTPHead.headerEnd(buf) {
                guard let head = HTTPHead.parse(buf.prefix(end - 4)) else { return self.send(c, .error(400, "requête illisible")) }
                self.handle(c, head, rest: buf.suffix(from: end))
            } else if error != nil || done || buf.count > 32 * 1024 {
                c.cancel()
            } else {
                self.readHead(c, buffer: buf)
            }
        }
    }

    private func handle(_ c: NWConnection, _ head: HTTPHead, rest: Data) {
        if head.method == "PUT" {
            switch core.beginUpload(head) {
            case .failure(let r): send(c, r)
            case .success(let up):
                guard let fh = try? FileHandle(forWritingTo: up.temporary) else { core.cancelUpload(up); return send(c, .error(500, "écriture impossible")) }
                var got = Int64(0)
                if !rest.isEmpty {
                    let part = rest.prefix(Int(up.length))
                    try? fh.write(contentsOf: part); got = Int64(part.count)
                }
                receiveBody(c, up, fh, got: got)
            }
            return
        }
        // Autres requêtes : petit corps (code d'accès) lu en entier.
        let length = Int(min(head.contentLength ?? 0, 64 * 1024))
        readBody(c, head, body: rest, length: length)
    }

    private func readBody(_ c: NWConnection, _ head: HTTPHead, body: Data, length: Int) {
        if body.count >= length { return send(c, core.respond(head, body: body.prefix(length))) }
        c.receive(minimumIncompleteLength: 1, maximumLength: length - body.count) { [weak self] data, _, done, error in
            guard let self else { return }
            if error != nil || (done && data == nil) { c.cancel(); return }
            self.readBody(c, head, body: body + (data ?? Data()), length: length)
        }
    }

    private func receiveBody(_ c: NWConnection, _ up: TransferCore.Upload, _ fh: FileHandle, got: Int64) {
        if got >= up.length {
            try? fh.close()
            return send(c, core.finishUpload(up, received: got))
        }
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, error in
            guard let self else { return }
            var n = got
            if let data, !data.isEmpty {
                let part = data.prefix(Int(up.length - got))
                do { try fh.write(contentsOf: part) } catch {
                    try? fh.close(); self.core.cancelUpload(up)
                    return self.send(c, .error(507, "espace insuffisant"))
                }
                n += Int64(part.count)
            }
            if n < up.length && (error != nil || done) {
                // Envoi interrompu (page fermée, réseau coupé) : fichier partiel effacé.
                try? fh.close(); self.core.cancelUpload(up); c.cancel()
                return
            }
            self.receiveBody(c, up, fh, got: n)
        }
    }

    private func send(_ c: NWConnection, _ r: HTTPResponse) {
        c.send(content: r.data, completion: .contentProcessed { _ in c.cancel() })
    }

    /// Adresse IPv4 du Wi-Fi (en0), nil sans Wi-Fi.
    static func wifiAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var found: String?
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let i = p.pointee
            guard let sa = i.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET), String(cString: i.ifa_name) == "en0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                found = String(cString: host)
            }
        }
        return found
    }
}
#endif
