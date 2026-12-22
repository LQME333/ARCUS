import CryptoKit
import Foundation
import Security
import UniformTypeIdentifiers

/// The certificate this Mac shows to https LocalSend devices: since LocalSend 1.19 they refuse clients without one.
/// Made once, only for this Mac, and kept with Arcus's private data, never in the user's keychain.
enum LanIdentity {
    struct Identity {
        let credential: URLCredential
        /// SHA-256 of the certificate, written as LocalSend does. It names this Mac when it offers files over https:
        /// LocalSend refuses a sender whose fingerprint is not that of the certificate it shows.
        let fingerprint: String
    }

    /// Read or made on first use, never on the main thread.
    static let shared: Identity? = load(from: URL.applicationSupportDirectory.appending(path: "Arcus/lan-identity.pem"))

    /// Whether a fingerprint heard on the network is this Mac under the name it has over https.
    static func isOwn(_ fingerprint: String) -> Bool {
        fingerprint.utf8.count == 64 && fingerprint.uppercased() == shared?.fingerprint
    }

    static func load(from file: URL) -> Identity? {
        if let text = try? String(contentsOf: file, encoding: .utf8), let saved = identity(pem: text) { return saved }
        guard let text = try? make(), let made = identity(pem: text) else { return nil }
        let manager = FileManager.default
        try? manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? manager.removeItem(at: file)
        _ = manager.createFile(atPath: file.path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o600])
        return made
    }

    private static let certificateMark = "-----BEGIN CERTIFICATE-----"

    static func fingerprint(of certificate: Data) -> String {
        SHA256.hash(data: certificate).map { String(format: "%02X", $0) }.joined()
    }

    private static func identity(pem: String) -> Identity? {
        guard let split = pem.range(of: certificateMark),
              let key = try? P256.Signing.PrivateKey(pemRepresentation: String(pem[..<split.lowerBound])),
              let end = pem.range(of: "-----END CERTIFICATE-----"), split.upperBound <= end.lowerBound,
              let der = Data(base64Encoded: String(pem[split.upperBound..<end.lowerBound]), options: .ignoreUnknownCharacters),
              let certificate = SecCertificateCreateWithData(nil, der as CFData),
              let shown = SecCertificateCopyKey(certificate).flatMap({ SecKeyCopyExternalRepresentation($0, nil) }) as Data?,
              shown == key.publicKey.x963Representation,
              let secret = SecKeyCreateWithData(key.x963Representation as CFData, [
                  kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeyClass: kSecAttrKeyClassPrivate
              ] as CFDictionary, nil),
              let identity = SecIdentityCreate(nil, certificate, secret) else { return nil }
        return Identity(credential: URLCredential(identity: identity, certificates: nil, persistence: .none),
                        fingerprint: fingerprint(of: der))
    }

    /// A new key and its self-signed certificate (X.509 v3, CN=Arcus, ECDSA P-256 with SHA-256) in PEM.
    private static func make() throws -> String {
        func item(_ tag: UInt8, _ parts: Data...) -> Data {
            let body = parts.reduce(Data(), +)
            var length = [UInt8](), rest = body.count
            while rest > 0 { length.insert(UInt8(rest & 0xFF), at: 0); rest >>= 8 }
            if body.count < 128 { length = [UInt8(body.count)] } else { length.insert(0x80 | UInt8(length.count), at: 0) }
            return Data([tag] + length) + body
        }
        let key = P256.Signing.PrivateKey()
        let algorithm = item(0x30, item(0x06, Data([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02])))
        let name = item(0x30, item(0x31, item(0x30, item(0x06, Data([0x55, 0x04, 0x03])), item(0x0C, Data("Arcus".utf8)))))
        // The first byte (0x40…0x7F) keeps the serial number positive and without leading zeros.
        let serial = Data([UInt8.random(in: 0x40...0x7F)] + (0..<15).map { _ in UInt8.random(in: 0...255) })
        // Wide dates, so a wrong clock on either side does not matter.
        let validity = item(0x30, item(0x17, Data("200101000000Z".utf8)), item(0x17, Data("491231235959Z".utf8)))
        let content = item(0x30, item(0xA0, item(0x02, Data([2]))), item(0x02, serial), algorithm, name, validity, name,
                           key.publicKey.derRepresentation)
        let signature = try key.signature(for: content).derRepresentation
        let certificate = item(0x30, content, algorithm, item(0x03, Data([0]) + signature))
        return key.pemRepresentation + "\n" + certificateMark + "\n"
            + certificate.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
            + "\n-----END CERTIFICATE-----\n"
    }
}

enum LocalSendClient {
    /// Without a peer (or with an http one) TLS is checked as usual; see `PeerDelegate` for https peers.
    static func session(for peer: LocalSend.Peer? = nil) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 90
        configuration.httpShouldSetCookies = false
        configuration.connectionProxyDictionary = [:]
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: PeerDelegate(peer), delegateQueue: nil)
    }

    /// Never follows redirects. LocalSend devices use self-signed certificates: for an https peer the certificate
    /// must be exactly the one whose SHA-256 the device announced as its fingerprint, and nothing else is accepted.
    private final class PeerDelegate: NSObject, URLSessionTaskDelegate {
        private let host: String?
        private let fingerprint: String

        init(_ peer: LocalSend.Peer?) {
            host = peer?.info.protocolName == "https" ? peer?.host : nil
            fingerprint = peer?.info.fingerprint.uppercased() ?? ""
        }

        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            let method = challenge.protectionSpace.authenticationMethod
            if host != nil, method == NSURLAuthenticationMethodClientCertificate {
                guard let credential = LanIdentity.shared?.credential else { return completionHandler(.cancelAuthenticationChallenge, nil) }
                return completionHandler(.useCredential, credential)
            }
            guard host != nil, method == NSURLAuthenticationMethodServerTrust else {
                return completionHandler(.performDefaultHandling, nil)
            }
            guard let trust = challenge.protectionSpace.serverTrust,
                  let certificate = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
                  LanIdentity.fingerprint(of: SecCertificateCopyData(certificate) as Data) == fingerprint else {
                return completionHandler(.cancelAuthenticationChallenge, nil)
            }
            completionHandler(.useCredential, URLCredential(trust: trust))
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func request(_ route: String, to peer: LocalSend.Peer, query: [URLQueryItem] = [],
                        timeout: TimeInterval = 90) throws -> URLRequest {
        guard let url = peer.endpoint(route, query) else { throw HTTPFailure(400) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        return request
    }

    static func json(_ route: String, to peer: LocalSend.Peer, _ body: some Encodable,
                     timeout: TimeInterval = 90) throws -> URLRequest {
        var request = try request(route, to: peer, timeout: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    /// The sender named in an offer to `peer`. Only there: with this name in `register`, LocalSend lists the Mac twice.
    private static func sender(_ device: LocalSend.Device, for peer: LocalSend.Peer) throws -> LocalSend.Device {
        guard peer.info.protocolName == "https" else { return device }
        guard let own = LanIdentity.shared else { throw URLError(.secureConnectionFailed) }
        var device = device
        device.fingerprint = own.fingerprint
        return device
    }

    /// The certificate of an https device was not the expected one, or no certificate could be agreed on.
    private static func insecure(_ error: Error) -> Bool {
        [.cancelled, .secureConnectionFailed, .serverCertificateUntrusted, .clientCertificateRejected, .userCancelledAuthentication]
            .contains((error as? URLError)?.code)
    }

    static func validate(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse else { throw HTTPFailure(500) }
        guard response.statusCode == 200 else { throw HTTPFailure(response.statusCode) }
    }

    static func register(with peer: LocalSend.Peer, as identity: LocalSend.Device) async throws -> LocalSend.Device {
        var identity = identity
        identity.announce = nil
        let request = try json("register", to: peer, identity, timeout: 3)
        let client = session(for: peer)
        defer { client.finishTasksAndInvalidate() }
        let (data, response) = try await client.data(for: request)
        try validate(response)
        guard data.count <= 64 * 1024 else { throw HTTPFailure(400) }
        var registered = try JSONDecoder().decode(LocalSend.Device.self, from: data)
        // It answered at this address: official replies do not repeat it. With https the certificate is the identity.
        registered.port = peer.info.port
        registered.protocolName = peer.info.protocolName
        if peer.info.protocolName == "https" { registered.fingerprint = peer.info.fingerprint }
        guard registered.isSupported else { throw HTTPFailure(400) }
        return registered
    }

    static func cancel(_ remoteID: String, on peer: LocalSend.Peer) async {
        guard let request = try? request(
            "cancel", to: peer, query: [URLQueryItem(name: "sessionId", value: remoteID)], timeout: 3
        ) else { return }
        let client = session(for: peer)
        defer { client.finishTasksAndInvalidate() }
        _ = try? await client.data(for: request)
    }

    private static func confirmUpload(to peer: LocalSend.Peer, parameters: [URLQueryItem],
                                      expected: LocalSend.UploadReceipt, using client: URLSession,
                                      receipts: Bool, send: () async throws -> Void) async throws {
        do {
            try await send()
        } catch {
            if receipts, !Task.isCancelled,
               await hasReceipt(expected, from: peer, parameters: parameters, using: client) {
                return
            }
            throw error
        }
    }

    private static func hasReceipt(_ expected: LocalSend.UploadReceipt, from peer: LocalSend.Peer,
                                   parameters: [URLQueryItem], using client: URLSession) async -> Bool {
        guard let request = try? request("upload-status", to: peer, query: parameters, timeout: 2) else {
            return false
        }
        // The first request may arrive while the receiver is committing the file.
        for delay in [0, 250, 750, 1_500] {
            do {
                try await Task.sleep(for: .milliseconds(delay))
                let (data, response) = try await client.data(for: request)
                try validate(response)
                let receipt = try JSONDecoder().decode(LocalSend.UploadReceipt.self, from: data)
                if !Task.isCancelled && receipt.offset == expected.offset && receipt.complete == expected.complete { return true }
            } catch {
                if Task.isCancelled { return false }
            }
        }
        return false
    }

    private struct SelectedFile {
        let url: URL
        let metadata: LocalSend.File

        init(_ url: URL) throws {
            let scope = url.startAccessingSecurityScopedResource()
            defer { if scope { url.stopAccessingSecurityScopedResource() } }
            let name = FileStore.wireName(url.lastPathComponent)
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentTypeKey, .fileSizeKey]
            let values = try url.resourceValues(forKeys: keys)
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize, FileStore.validName(name) else { throw HTTPFailure(400) }

            self.url = url
            metadata = LocalSend.File(id: UUID().uuidString, fileName: name, size: Int64(size),
                                      fileType: values.contentType?.preferredMIMEType ?? "application/octet-stream")
        }

        func upload(to peer: LocalSend.Peer, sessionID: String, token: String,
                    chunkSize: Int?, receipts: Bool, using client: URLSession,
                    progress: @escaping @Sendable (Int64) async -> Void) async throws {
            let scope = url.startAccessingSecurityScopedResource()
            defer { if scope { url.stopAccessingSecurityScopedResource() } }
            let parameters = [
                URLQueryItem(name: "sessionId", value: sessionID),
                URLQueryItem(name: "fileId", value: metadata.id),
                URLQueryItem(name: "token", value: token)
            ]
            if let chunkSize {
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                var offset: Int64 = 0
                repeat {
                    try Task.checkCancellation()
                    let length = Int(min(Int64(chunkSize), metadata.size - offset))
                    var data = Data()
                    while data.count < length {
                        let count = min(LocalSend.chunkSize, length - data.count)
                        guard let block = try handle.read(upToCount: count), !block.isEmpty else {
                            throw HTTPFailure(400)
                        }
                        data.append(block)
                    }
                    let query = parameters + [URLQueryItem(name: "arcusOffset", value: String(offset))]
                    var request = try LocalSendClient.request("upload", to: peer, query: query)
                    request.setValue(metadata.fileType, forHTTPHeaderField: "Content-Type")
                    let end = offset + Int64(length)
                    let expected = LocalSend.UploadReceipt(offset: end, complete: end == metadata.size)
                    try await confirmUpload(to: peer, parameters: parameters, expected: expected,
                                            using: client, receipts: receipts) {
                        let (_, response) = try await client.upload(for: request, from: data)
                        try validate(response)
                    }
                    offset = end
                    await progress(offset)
                } while offset < metadata.size
            } else {
                var request = try LocalSendClient.request("upload", to: peer, query: parameters)
                request.setValue(metadata.fileType, forHTTPHeaderField: "Content-Type")
                request.setValue(String(metadata.size), forHTTPHeaderField: "Content-Length")
                let delegate = UploadProgress(progress)
                let expected = LocalSend.UploadReceipt(offset: metadata.size, complete: true)
                try await confirmUpload(to: peer, parameters: parameters, expected: expected,
                                        using: client, receipts: receipts) {
                    let (_, response) = try await client.upload(for: request, fromFile: url, delegate: delegate)
                    try validate(response)
                }
            }
        }
    }

    @discardableResult
    static func send(id: UUID, files: [URL], to peer: LocalSend.Peer, as device: LocalSend.Device,
                     conversation: Bool = false, partial: Bool = true,
                     sent: (@Sendable (URL, LocalSend.File) async throws -> Void)? = nil,
                     update: @escaping @Sendable (TransferUpdate) async -> Void) async -> TransferUpdate.Phase {
        let client = session(for: peer)
        defer { client.finishTasksAndInvalidate() }
        var name = files.count == 1 ? files.first?.lastPathComponent : nil
        var total: Int64 = 0
        var countSent: Int64 = 0
        var started = Date.now
        func finishEmpty() async -> TransferUpdate.Phase {
            await update(TransferUpdate(id: id, peerID: peer.id, fileName: name, total: total, received: 0,
                                        started: started, phase: .nothing, fileCount: files.count))
            return .nothing
        }
        var remoteID: String?
        var count = files.count
        do {
            try Task.checkCancellation()
            guard (1...LocalSend.maxFiles).contains(files.count) else { throw HTTPFailure(400) }
            var selection = try files.map(SelectedFile.init)
            for item in selection {
                let (sum, overflow) = total.addingReportingOverflow(item.metadata.size)
                guard !overflow else { throw HTTPFailure(400) }
                total = sum
            }
            await update(TransferUpdate(id: id, peerID: peer.id, fileName: name, total: total,
                                        received: 0, started: started, phase: .awaitingApproval,
                                        fileCount: files.count))

            let entries = Dictionary(uniqueKeysWithValues: selection.map { ($0.metadata.id, $0.metadata) })
            let payload = LocalSend.Prepare(info: try sender(device, for: peer), files: entries, arcusChunked: true,
                                            arcusChat: conversation ? true : nil)
            let request = try json("prepare-upload", to: peer, payload)
            let (data, response) = try await client.data(for: request)
            if (response as? HTTPURLResponse)?.statusCode == 204 { return await finishEmpty() }
            try validate(response)
            let prepared = try JSONDecoder().decode(LocalSend.Prepared.self, from: data)
            // The other person may take only some of the files (queued ones go all together or not at all).
            if partial { selection.removeAll { prepared.files[$0.metadata.id] == nil } }
            if selection.isEmpty { return await finishEmpty() }
            if selection.count < files.count {
                count = selection.count
                name = count == 1 ? selection[0].metadata.fileName : nil
                total = selection.reduce(0) { $0 + $1.metadata.size }
            }
            remoteID = prepared.sessionId
            if let size = prepared.arcusChunkSize, !(1...LocalSend.maxUploadChunk).contains(size) {
                throw HTTPFailure(400)
            }

            started = .now
            for item in selection {
                try Task.checkCancellation()
                guard let token = prepared.files[item.metadata.id] else { throw HTTPFailure(500) }
                let base = countSent
                let batchSize = total
                let startTime = started
                let batchCount = count
                let progress: @Sendable (Int64) async -> Void = { bytes in
                    await update(TransferUpdate(id: id, peerID: peer.id, fileName: item.metadata.fileName,
                                                total: batchSize, received: base + min(bytes, item.metadata.size),
                                                started: startTime, phase: .running, fileCount: batchCount))
                }
                await progress(0)
                try await item.upload(to: peer, sessionID: prepared.sessionId, token: token,
                                      chunkSize: prepared.arcusChunkSize, receipts: prepared.arcusReceipts == true,
                                      using: client, progress: progress)
                countSent += item.metadata.size
                if let sent { try await sent(item.url, item.metadata) }
            }
            await update(TransferUpdate(id: id, peerID: peer.id, fileName: name, total: total,
                                        received: countSent, started: started, phase: .complete(nil),
                                        fileCount: count, problem: count < files.count ? "transfer_partial" : nil))
            return .complete(nil)
        } catch {
            // An https device with another certificate also ends as "cancelled", but nobody cancelled it.
            let wasCancelled = Task.isCancelled || (peer.info.protocolName == "http" && (error as? URLError)?.code == .cancelled)
            if let remoteID {
                await Task.detached { await cancel(remoteID, on: peer) }.value
            }
            // On a connection with a client certificate, URLSession turns the answer 403 (declined) into this error.
            let status = (error as? URLError)?.code == .clientCertificateRequired ? 403 : (error as? HTTPFailure)?.status
            let phase: TransferUpdate.Phase
            if wasCancelled { phase = .cancelled }
            else if status == 403 { phase = .rejected }
            else if remoteID == nil, status == 409 { phase = .busy }
            else { phase = .failed }
            var problem: String?
            if remoteID == nil, status == 401 { problem = "transfer_pin" }
            else if case .failed = phase, peer.info.protocolName == "https", insecure(error) { problem = "transfer_insecure" }
            await update(TransferUpdate(id: id, peerID: peer.id, fileName: name, total: total,
                                        received: countSent, started: started, phase: phase, fileCount: count,
                                        problem: problem))
            return phase
        }
    }

    private final class UploadProgress: NSObject, URLSessionTaskDelegate {
        private let callback: @Sendable (Int64) async -> Void

        init(_ callback: @escaping @Sendable (Int64) async -> Void) { self.callback = callback }

        func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                        totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
            Task { await callback(totalBytesSent) }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
