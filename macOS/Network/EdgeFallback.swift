import Foundation
import Network
import Security

/// Some home broadband in China hijacks the exact Cloudflare addresses DNS returns for workers.dev and answers
/// with a forged certificate. The rest of Cloudflare's 104.21.0.0/16 and 172.67.0.0/16 ranges serves the same
/// hostname, so after such a failure the request is retried through neighbouring addresses and a few fixed ones.
/// TLS still uses the real hostname for SNI and the certificate must be valid for it, so an intercepted
/// connection is never accepted. Same behaviour as the Windows and Linux app.
enum EdgeFallback {
    static let fixed = ["104.21.48.1", "172.67.140.1", "104.21.1.1", "172.67.70.9"]

    struct Reply: Sendable { let status: Int; let body: Data }

    /// Addresses next to `ip` in the same /24 (…+1, …-1, …+2), never .0 or .255.
    static func neighbours(_ ip: String) -> [String] {
        let parts = ip.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return [] }
        return [1, -1, 2].map { d in
            let last = (parts[3] - 1 + d + 254) % 254 + 1
            return "\(parts[0]).\(parts[1]).\(parts[2]).\(last)"
        }
    }

    /// IPv4 addresses the system resolver returns for `host`.
    static func resolve(_ host: String) -> [String] {
        var hints = addrinfo(ai_flags: 0, ai_family: AF_INET, ai_socktype: SOCK_STREAM, ai_protocol: 0,
                             ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, "443", &hints, &list) == 0, let first = list else { return [] }
        defer { freeaddrinfo(first) }
        var out: [String] = []
        var node: UnsafeMutablePointer<addrinfo>? = first
        while let current = node {
            if let address = current.pointee.ai_addr, current.pointee.ai_family == AF_INET {
                var name = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { pointer in
                    var raw = pointer.pointee.sin_addr
                    _ = inet_ntop(AF_INET, &raw, &name, socklen_t(INET_ADDRSTRLEN))
                }
                let text = String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                if !out.contains(text) { out.append(text) }
            }
            node = current.pointee.ai_next
        }
        return out
    }

    /// Candidates to try after `failed` (the address that just failed, if known).
    static func candidates(for host: String, skipping failed: String?) -> [String] {
        let resolved = resolve(host)
        var seen = Set(resolved + [failed].compactMap { $0 })
        var out: [String] = []
        for ip in resolved.flatMap(neighbours) + fixed where !seen.contains(ip) { seen.insert(ip); out.append(ip) }
        return out
    }

    /// POSTs `body` to `url` through the IPv4 address `ip` with HTTP/1.1 over TLS.
    static func post(ip: String, url: URL, headers: [String: String], body: Data, timeout: TimeInterval) async throws -> Reply {
        guard let host = url.host else { throw URLError(.badURL) }
        var path = url.path.isEmpty ? "/" : url.path
        if let query = url.query { path += "?" + query }
        var head = "POST \(path) HTTP/1.1\r\nHost: \(host)\r\nContent-Length: \(body.count)\r\nConnection: close\r\nAccept-Encoding: identity\r\n"
        for (name, value) in headers { head += "\(name): \(value)\r\n" }
        var request = Data((head + "\r\n").utf8)
        request.append(body)
        let raw = try await EdgeConnection(ip: ip, host: host, timeout: timeout).exchange(request)
        return try parse(raw)
    }

    static func parse(_ raw: Data) throws -> Reply {
        guard let split = raw.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: raw[..<split.lowerBound], encoding: .utf8) else { throw URLError(.badServerResponse) }
        let lines = head.components(separatedBy: "\r\n")
        let fields = lines.first?.split(separator: " ") ?? []
        guard fields.count >= 2, let status = Int(fields[1]) else { throw URLError(.badServerResponse) }
        var body = Data(raw[split.upperBound...])
        let chunked = lines.dropFirst().contains { $0.lowercased().hasPrefix("transfer-encoding:") && $0.lowercased().contains("chunked") }
        if chunked { body = try dechunk(body) }
        else if let length = lines.dropFirst().first(where: { $0.lowercased().hasPrefix("content-length:") })
            .flatMap({ Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) }), body.count < length {
            throw URLError(.networkConnectionLost) // cut off: never take half an attachment for a whole one
        }
        return Reply(status: status, body: body)
    }

    static func dechunk(_ data: Data) throws -> Data {
        var out = Data(), index = data.startIndex, ended = false
        let crlf = Data("\r\n".utf8)
        while index < data.endIndex {
            guard let end = data.range(of: crlf, in: index..<data.endIndex),
                  let line = String(data: data[index..<end.lowerBound], encoding: .ascii),
                  let size = Int(line.split(separator: ";").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? "", radix: 16)
            else { throw URLError(.badServerResponse) }
            if size == 0 { ended = true; break }
            let start = end.upperBound
            guard data.distance(from: start, to: data.endIndex) >= size + 2 else { throw URLError(.badServerResponse) }
            let stop = data.index(start, offsetBy: size)
            out.append(data[start..<stop])
            index = data.index(stop, offsetBy: 2)
        }
        guard ended else { throw URLError(.networkConnectionLost) }
        return out
    }
}

/// One TLS connection to a fixed address that validates the certificate for `host`.
private final class EdgeConnection: @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "arcus.edge")
    private let timeout: TimeInterval
    private var received = Data()
    private var finished = false
    private var ready = false
    private static let handshakeLimit: TimeInterval = 8
    private var continuation: CheckedContinuation<Data, Error>?

    init(ip: String, host: String, timeout: TimeInterval) {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_tls_server_name(options, host)
        sec_protocol_options_add_tls_application_protocol(options, "http/1.1")
        sec_protocol_options_set_verify_block(options, { _, trust, complete in
            let reference = sec_trust_copy_ref(trust).takeRetainedValue()
            SecTrustSetPolicies(reference, SecPolicyCreateSSL(true, host as CFString))
            var error: CFError?
            complete(SecTrustEvaluateWithError(reference, &error))
        }, DispatchQueue(label: "arcus.edge.verify"))
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 8
        connection = NWConnection(host: NWEndpoint.Host(ip), port: 443, using: NWParameters(tls: tls, tcp: tcp))
        self.timeout = timeout
    }

    func exchange(_ request: Data) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                self.continuation = continuation
                self.connection.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.ready = true
                        self.connection.send(content: request, completion: .contentProcessed { error in
                            if let error { self.finish(.failure(error)) } else { self.read() }
                        })
                    case .failed(let error), .waiting(let error): self.finish(.failure(error))
                    default: break
                    }
                }
                self.connection.start(queue: self.queue)
                // An address that is filtered often accepts TCP and then never finishes the TLS handshake.
                self.queue.asyncAfter(deadline: .now() + EdgeConnection.handshakeLimit) { [weak self] in
                    guard let self, !self.ready else { return }
                    self.finish(.failure(URLError(.timedOut)))
                }
                self.queue.asyncAfter(deadline: .now() + self.timeout) { [weak self] in self?.finish(.failure(URLError(.timedOut))) }
            }
        }
    }

    private func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, complete, error in
            guard let self else { return }
            if let data { self.received.append(data) }
            if let error { self.finish(self.received.isEmpty ? .failure(error) : .success(self.received)) }
            else if complete { self.finish(.success(self.received)) }
            else { self.read() }
        }
    }

    private func finish(_ result: Result<Data, Error>) {
        guard !finished else { return }
        finished = true
        connection.cancel()
        continuation?.resume(with: result)
        continuation = nil
    }
}
