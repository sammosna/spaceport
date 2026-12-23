import Foundation

/// Canale locale per Raycast: un socket Unix nella cartella dell'app, accessibile solo al tuo utente.
/// Ogni connessione porta una riga JSON e riceve una riga JSON.
struct ControlRequest: Decodable {
    let action: String
    var key: String?
    var name: String?
    var newName: String?
    var color: String?
    var overwrite: Bool?
    /// L'app risponde subito e agisce dopo la chiusura di Raycast, che può terminare l'estensione
    var detached: Bool?
}

struct ControlResponse: Encodable {
    struct Space: Encodable {
        let key: String
        let number: Int
        let isCurrent: Bool
        let isPrevious: Bool
        let name: String?
        let color: String?
        let saved: String?
        let changed: Bool
    }
    struct Save: Encodable {
        let name: String
        let summary: String
        let color: String?
    }
    struct PaletteColor: Encodable {
        let name: String
        let hex: String
    }

    var ok = true
    var error: String?
    /// Codice per gli errori che l'estensione gestisce, per esempio "exists"
    var code: String?
    var message: String?
    var spaces: [Space]?
    var saves: [Save]?
    var palette: [PaletteColor]?

    static func failure(_ error: String, code: String? = nil) -> ControlResponse {
        ControlResponse(ok: false, error: error, code: code)
    }
}

final class ControlServer {
    typealias Handler = (ControlRequest, @escaping (ControlResponse) -> Void) -> Void
    private let path: String
    private let handler: Handler
    private let queue = DispatchQueue(label: "spaceport.control", attributes: .concurrent)
    private var listener: Int32 = -1

    init(path: String, handler: @escaping Handler) {
        self.path = path
        self.handler = handler
    }

    @discardableResult
    func start() -> Bool {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return false }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }

        signal(SIGPIPE, SIG_IGN) // se il client chiude prima della risposta, l'app non deve terminare
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        unlink(path)
        let oldMask = umask(0o177) // il socket nasce leggibile solo da te
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        umask(oldMask)
        guard bound == 0, listen(fd, 8) == 0 else {
            close(fd)
            return false
        }
        listener = fd
        Thread.detachNewThread { [weak self] in
            while let self {
                let client = accept(fd, nil, nil)
                if client < 0 {
                    if errno == EINTR { continue }
                    return
                }
                self.queue.async { self.serve(client) }
            }
        }
        return true
    }

    private func serve(_ client: Int32) {
        defer { close(client) }
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let response: ControlResponse
        if let line = readLine(client), let request = try? JSONDecoder().decode(ControlRequest.self, from: line) {
            response = run(request)
        } else {
            response = .failure("Richiesta non valida")
        }
        guard var data = try? JSONEncoder().encode(response) else { return }
        data.append(10)
        data.withUnsafeBytes { buffer in
            var sent = 0
            while sent < buffer.count {
                let n = write(client, buffer.baseAddress! + sent, buffer.count - sent)
                if n <= 0 { return }
                sent += n
            }
        }
    }

    private func readLine(_ client: Int32) -> Data? {
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while data.count < 65536 {
            let n = read(client, &chunk, chunk.count)
            guard n > 0 else { return nil }
            data.append(contentsOf: chunk[0..<n])
            if let end = data.firstIndex(of: 10) { return data[data.startIndex..<end] }
        }
        return nil
    }

    /// L'app lavora sul thread principale; qui si aspetta la risposta
    private func run(_ request: ControlRequest) -> ControlResponse {
        let done = DispatchSemaphore(value: 0)
        var result = ControlResponse.failure("Spaceport non ha risposto in tempo")
        let lock = NSLock()
        DispatchQueue.main.async {
            self.handler(request) { response in
                lock.lock()
                result = response
                lock.unlock()
                done.signal()
            }
        }
        _ = done.wait(timeout: .now() + 90)
        lock.lock()
        defer { lock.unlock() }
        return result
    }
}
