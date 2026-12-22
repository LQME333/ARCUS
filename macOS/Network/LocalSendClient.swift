import Foundation
import UniformTypeIdentifiers

enum LocalSendClient {
    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 90
        configuration.httpShouldSetCookies = false
        configuration.connectionProxyDictionary = [:]
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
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

    static func validate(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse else { throw HTTPFailure(500) }
        guard response.statusCode == 200 else { throw HTTPFailure(response.statusCode) }
    }

    static func register(with peer: LocalSend.Peer, as identity: LocalSend.Device) async throws -> LocalSend.Device {
        var identity = identity
        identity.announce = nil
        let request = try json("register", to: peer, identity, timeout: 3)
        let client = session()
        defer { client.finishTasksAndInvalidate() }
        let (data, response) = try await client.data(for: request)
        try validate(response)
        guard data.count <= 64 * 1024 else { throw HTTPFailure(400) }
        let registered = try JSONDecoder().decode(LocalSend.Device.self, from: data)
        guard registered.isSupported else { throw HTTPFailure(400) }
        return registered
    }

    static func cancel(_ remoteID: String, on peer: LocalSend.Peer) async {
        guard let request = try? request(
            "cancel", to: peer, query: [URLQueryItem(name: "sessionId", value: remoteID)], timeout: 3
        ) else { return }
        let client = session()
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
        let client = session()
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
            let payload = LocalSend.Prepare(info: device, files: entries, arcusChunked: true,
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
            let wasCancelled = Task.isCancelled || (error as? URLError)?.code == .cancelled
            if let remoteID {
                await Task.detached { await cancel(remoteID, on: peer) }.value
            }
            let status = (error as? HTTPFailure)?.status
            let phase: TransferUpdate.Phase
            if wasCancelled { phase = .cancelled }
            else if status == 403 { phase = .rejected }
            else if remoteID == nil, status == 409 { phase = .busy }
            else { phase = .failed }
            await update(TransferUpdate(id: id, peerID: peer.id, fileName: name, total: total,
                                        received: countSent, started: started, phase: phase, fileCount: count))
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
