import Foundation
import Network

struct HTTPFailure: Error {
    let status: Int
    init(_ status: Int) { self.status = status }
}

struct HTTPRequest: Sendable {
    let path: String
    let query: [URLQueryItem]
    let length: Int64
    let expectsContinue: Bool
    let host: String

    func parameter(_ name: String) -> String? {
        let matches = query.filter { $0.name == name }
        return matches.count == 1 ? matches[0].value : nil
    }
}

struct HTTPResponse: Sendable {
    var status: Int
    var data = Data()
    var onFailure: (@Sendable () async -> Void)?

    static func json(_ value: some Encodable) throws -> Self {
        Self(status: 200, data: try JSONEncoder().encode(value))
    }
}

actor HTTPStream {
    nonisolated let connection: NWConnection
    private var buffered = Data()
    private let delimiter = Data([13, 10, 13, 10])
    private let headerLimit = 16 * 1024
    private var watch: Task<Void, Never>?
    private var timedOut = false

    init(_ connection: NWConnection) { self.connection = connection }

    // Called after the request body has been consumed while an approval is pending.
    nonisolated func waitForDisconnect() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, _ in
                continuation.resume()
            }
        }
    }

    private func receive() async throws -> Data {
        watch?.cancel()
        watch = Task {
            do {
                try await Task.sleep(for: .seconds(30))
                timedOut = true
                connection.cancel()
            } catch { }
        }
        defer { watch?.cancel() }
        let batch: Data = try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: LocalSend.chunkSize) { data, _, _, error in
                if let data, !data.isEmpty { continuation.resume(returning: data) }
                else { continuation.resume(throwing: error ?? HTTPFailure(400)) }
            }
        }
        guard !timedOut else { throw HTTPFailure(400) }
        return batch
    }

    func request() async throws -> HTTPRequest {
        while true {
            if let boundary = buffered.range(of: delimiter) {
                guard boundary.lowerBound <= headerLimit,
                      let headers = String(data: buffered[..<boundary.lowerBound], encoding: .utf8)
                else { throw HTTPFailure(400) }
                buffered = Data(buffered[boundary.upperBound...])
                return try parse(headers)
            }
            guard buffered.count < headerLimit + delimiter.count else { throw HTTPFailure(400) }
            buffered.append(try await receive())
        }
    }

    private func parse(_ headers: String) throws -> HTTPRequest {
        let lines = headers.components(separatedBy: "\r\n")
        let requestLine = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard requestLine.count == 3, requestLine[0] == "POST",
              requestLine[2] == "HTTP/1.1" || requestLine[2] == "HTTP/1.0",
              requestLine[1].first == "/", !requestLine[1].hasPrefix("//"),
              let target = URLComponents(string: String(requestLine[1])), target.fragment == nil,
              case let .hostPort(address, _) = connection.endpoint
        else { throw HTTPFailure(400) }

        var length: Int64?
        var expectsContinue = false
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex,
                  line[..<colon].utf8.allSatisfy({ (33...126).contains($0) }),
                  !line.utf8.contains(where: { ($0 < 32 && $0 != 9) || $0 == 127 })
            else { throw HTTPFailure(400) }
            let name = line[..<colon].lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch name {
            case "content-length":
                guard length == nil, !value.isEmpty,
                      value.utf8.allSatisfy({ (48...57).contains($0) }),
                      let bytes = Int64(value)
                else { throw HTTPFailure(400) }
                length = bytes
            case "transfer-encoding":
                throw HTTPFailure(400)
            case "expect":
                guard value.lowercased() == "100-continue" else { throw HTTPFailure(417) }
                expectsContinue = true
            default:
                break
            }
        }

        return HTTPRequest(path: target.percentEncodedPath, query: target.queryItems ?? [],
                           length: length ?? 0, expectsContinue: expectsContinue,
                           host: address.debugDescription)
    }

    func bodyChunk(upTo maximum: Int64) async throws -> Data {
        if buffered.isEmpty { buffered = try await receive() }
        let count = Int(min(maximum, Int64(buffered.count)))
        let chunk = Data(buffered.prefix(count))
        buffered = Data(buffered.dropFirst(count))
        return chunk
    }

    func metadata(for request: HTTPRequest) async throws -> Data {
        guard request.length <= 64 * 1024 else { throw HTTPFailure(413) }
        if request.expectsContinue { try await sendContinue() }
        var data = Data()
        while data.count < request.length {
            data.append(try await bodyChunk(upTo: request.length - Int64(data.count)))
        }
        return data
    }

    func sendContinue() async throws {
        try await send(Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), final: false)
    }

    func respond(_ response: HTTPResponse) async throws {
        let reason: String
        switch response.status {
        case 200: reason = "OK"
        case 204: reason = "No Content"
        case 400: reason = "Bad Request"
        case 403: reason = "Forbidden"
        case 404: reason = "Not Found"
        case 409: reason = "Conflict"
        case 413: reason = "Content Too Large"
        case 417: reason = "Expectation Failed"
        default: reason = "Internal Server Error"
        }
        var header = "HTTP/1.1 \(response.status) \(reason)\r\nConnection: close\r\n"
        if response.status != 204 { header += "Content-Length: \(response.data.count)\r\n" }
        if !response.data.isEmpty { header += "Content-Type: application/json\r\n" }
        var packet = Data((header + "\r\n").utf8)
        packet.append(response.data)
        try await send(packet, final: true)
    }

    private func send(_ data: Data, final: Bool) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.send(content: data, contentContext: final ? .finalMessage : .defaultMessage,
                            isComplete: true, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            })
        }
    }
}

final class MiniHTTPServer: Sendable {
    typealias Handler = @Sendable (HTTPRequest, HTTPStream) async throws -> HTTPResponse
    private let listener: NWListener
    private let queue = DispatchQueue(label: "arcus.http")

    init(port: UInt16 = LocalSend.port, loopbackOnly: Bool = false, handler: @escaping Handler) throws {
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = false
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else { throw HTTPFailure(500) }
        if loopbackOnly {
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: endpointPort)
            listener = try NWListener(using: parameters)
        } else {
            listener = try NWListener(using: parameters, on: endpointPort)
        }
        listener.newConnectionHandler = { [queue] connection in
            let stream = HTTPStream(connection)
            connection.start(queue: queue)
            Task {
                defer { connection.cancel() }
                let result: HTTPResponse
                do { result = try await handler(stream.request(), stream) }
                catch let error as HTTPFailure { result = HTTPResponse(status: error.status) }
                catch { result = HTTPResponse(status: 500) }
                do { try await stream.respond(result) }
                catch { await result.onFailure?() }
            }
        }
    }

    func start(stateChanged: @escaping @Sendable (NWListener.State) -> Void = { _ in }) {
        listener.stateUpdateHandler = stateChanged
        listener.start(queue: queue)
    }

    func stop() { listener.cancel() }
}
