import Foundation

struct TransferUpdate: Sendable {
    enum Phase: Sendable {
        case awaitingApproval, running, complete(URL?), rejected, busy, cancelled, failed
    }

    let id: UUID
    let peerID: String
    let fileName: String?
    let total: Int64
    let received: Int64
    let started: Date
    let phase: Phase
    var fileCount = 1
    var savedFiles: [URL] = []
    var incomingChat = false
    var acceptedAutomatically = false
}

struct IncomingOffer: Sendable, Identifiable {
    let id: UUID
    let device: LocalSend.Device
    let files: [LocalSend.File]
    let total: Int64

    var singleFileName: String? { files.count == 1 ? files.first?.fileName : nil }
}

actor TransferSlot {
    private var active: UUID?

    func acquire(_ id: UUID) -> Bool {
        guard active == nil else { return false }
        active = id
        return true
    }

    func release(_ id: UUID) {
        if active == id { active = nil }
    }
}

actor LocalSendReceiver {
    typealias Confirmation = @Sendable (IncomingOffer) async -> Void
    typealias Update = @Sendable (TransferUpdate) async -> Void
    typealias Message = @Sendable (ChatEnvelope, String) async throws -> Void
    typealias Attachment = @Sendable (URL, LocalSend.File, String) async throws -> Void

    private struct Session {
        let offer: IncomingOffer
        let host: String
        let tokens: [String: String]
        let conversation: Bool
        var decision: AsyncStream<Bool>.Continuation?
        var deadline: Task<Void, Never>?
        var stream: HTTPStream?
        var partial: FileStore.Partial?
        var currentFile: LocalSend.File?
        var saved: [String: Int64] = [:]
        var savedFiles: [URL] = []
        var acceptedAutomatically = false
        var totalReceived: Int64 = 0
        var started = Date.now
        var lastUpdate = Date.distantPast
        var committing = false

        func update(_ phase: TransferUpdate.Phase) -> TransferUpdate {
            TransferUpdate(id: offer.id, peerID: offer.device.fingerprint, fileName: currentFile?.fileName ?? offer.singleFileName,
                           total: offer.total, received: totalReceived, started: started, phase: phase,
                           fileCount: offer.files.count, incomingChat: conversation,
                           acceptedAutomatically: acceptedAutomatically)
        }
    }

    private struct CompletedBatch {
        let host: String
        let tokens: [String: String]
        let saved: [String: Int64]
        let expires: Date
    }

    private let owner: UUID
    private let slot: TransferSlot
    private let directory: @Sendable () async -> URL
    private let device: @Sendable () async -> LocalSend.Device
    private let discovered: @Sendable (LocalSend.Device, String) async -> Void
    private let confirmation: Confirmation?
    private let updates: Update
    private let message: Message?
    private let attachment: Attachment?
    static let chatStaging = URL.temporaryDirectory
    private var session: Session?
    private var completed: [UUID: CompletedBatch] = [:]

    init(slot: TransferSlot, owner: UUID,
         directory: @escaping @Sendable () async -> URL,
         device: @escaping @Sendable () async -> LocalSend.Device,
         discovered: @escaping @Sendable (LocalSend.Device, String) async -> Void,
         confirmation: Confirmation?,
         updates: @escaping Update, message: Message? = nil, attachment: Attachment? = nil) {
        self.slot = slot
        self.owner = owner
        self.directory = directory
        self.device = device
        self.discovered = discovered
        self.confirmation = confirmation
        self.updates = updates
        self.message = message
        self.attachment = attachment
    }

    func handle(_ request: HTTPRequest, stream: HTTPStream) async throws -> HTTPResponse {
        switch request.path {
        case LocalSend.root + "register":
            let other = try await decode(LocalSend.Device.self, from: request, stream: stream)
            let selfInfo = await device()
            guard other.isSupported else { throw HTTPFailure(400) }
            if other.fingerprint != selfInfo.fingerprint { await discovered(other, request.host) }
            return try .json(selfInfo)
        case LocalSend.root + "prepare-upload":
            return try await prepare(request, stream: stream)
        case LocalSend.root + "arcus-chat":
            guard let message else { throw HTTPFailure(404) }
            let envelope = try await decode(ChatEnvelope.self, from: request, stream: stream)
            guard envelope.validText else { throw HTTPFailure(400) }
            try await message(envelope, request.host)
            return HTTPResponse(status: 200)
        case LocalSend.root + "upload":
            return try await upload(request, stream: stream)
        case LocalSend.root + "upload-status":
            return try uploadStatus(request)
        case LocalSend.root + "cancel":
            guard request.length == 0, let current = session,
                  request.parameter("sessionId") == current.offer.id.uuidString,
                  request.host == current.host else { throw HTTPFailure(400) }
            await cancel(current.offer.id)
            return HTTPResponse(status: 200)
        default:
            throw HTTPFailure(404)
        }
    }

    private func decode<Value: Decodable>(_ type: Value.Type, from request: HTTPRequest,
                                          stream: HTTPStream) async throws -> Value {
        let data = try await stream.metadata(for: request)
        do { return try JSONDecoder().decode(type, from: data) }
        catch { throw HTTPFailure(400) }
    }

    private func prepare(_ request: HTTPRequest, stream: HTTPStream) async throws -> HTTPResponse {
        let prepare = try await decode(LocalSend.Prepare.self, from: request, stream: stream)
        guard prepare.info.isSupported, (1...LocalSend.maxFiles).contains(prepare.files.count) else {
            throw HTTPFailure(400)
        }
        var total: Int64 = 0
        for (key, file) in prepare.files {
            guard !key.isEmpty, key == file.id, file.size >= 0, FileStore.validName(file.fileName) else {
                throw HTTPFailure(400)
            }
            let (sum, overflow) = total.addingReportingOverflow(file.size)
            guard !overflow else { throw HTTPFailure(400) }
            total = sum
        }

        let files = prepare.files.values.sorted { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }
        let offer = IncomingOffer(id: UUID(), device: prepare.info, files: files, total: total)
        guard await slot.acquire(offer.id) else { throw HTTPFailure(409) }
        let tokens = prepare.files.mapValues { _ in UUID().uuidString }
        let conversation = prepare.arcusChat == true && prepare.info.arcusChat == true && attachment != nil
        session = Session(offer: offer, host: request.host, tokens: tokens, conversation: conversation)

        if conversation {
            await discovered(prepare.info, request.host)
        } else if let confirmation {
            let decisions = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingNewest(1))
            session?.decision = decisions.continuation
            session?.deadline = Task { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(60))
                    await self?.decide(offer.id, accept: false)
                } catch { }
            }
            let watch = Task { [weak self] in
                await stream.waitForDisconnect()
                guard !Task.isCancelled else { return }
                await self?.cancelBeforeUpload(offer.id)
            }
            defer { watch.cancel() }

            await confirmation(offer)
            var iterator = decisions.stream.makeAsyncIterator()
            let accepted = await iterator.next() ?? false
            guard accepted, session?.offer.id == offer.id else {
                await finish(offer.id, phase: .rejected)
                throw HTTPFailure(403)
            }
        }

        guard session?.offer.id == offer.id else { throw HTTPFailure(403) }
        armIdleDeadline(for: offer.id)
        var response = try HTTPResponse.json(
            LocalSend.Prepared(sessionId: offer.id.uuidString, files: tokens, arcusReceipts: true)
        )
        response.onFailure = { [weak self] in await self?.cancelBeforeUpload(offer.id) }
        return response
    }

    private func cancelBeforeUpload(_ id: UUID) async {
        guard let session, session.offer.id == id, session.stream == nil, session.saved.isEmpty else { return }
        await cancel(id)
    }

    private func armIdleDeadline(for id: UUID) {
        session?.deadline?.cancel()
        session?.deadline = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(30))
                await self?.cancel(id)
            } catch { }
        }
    }

    func decide(_ id: UUID, accept: Bool, automatically: Bool = false) {
        guard session?.offer.id == id, let decision = session?.decision else { return }
        session?.deadline?.cancel()
        session?.deadline = nil
        session?.decision = nil
        session?.acceptedAutomatically = accept && automatically
        decision.yield(accept)
        decision.finish()
    }

    func cancel(_ id: UUID) async {
        guard session?.offer.id == id, session?.committing == false else { return }
        decide(id, accept: false)
        session?.stream?.connection.cancel()
        await finish(id, phase: .cancelled)
    }

    private func uploadStatus(_ request: HTTPRequest) throws -> HTTPResponse {
        guard request.length == 0, let sessionID = request.parameter("sessionId"),
              let id = UUID(uuidString: sessionID), let file = request.parameter("fileId"),
              let token = request.parameter("token") else { throw HTTPFailure(400) }

        let offset: Int64?
        if let session, session.offer.id == id, session.host == request.host, session.tokens[file] == token {
            offset = session.saved[file]
        } else if let batch = completed[id], batch.expires > .now,
                  batch.host == request.host, batch.tokens[file] == token {
            offset = batch.saved[file]
        } else {
            offset = nil
        }
        guard let offset else { throw HTTPFailure(404) }
        return try .json(LocalSend.UploadReceipt(offset: offset, complete: true))
    }

    private func upload(_ request: HTTPRequest, stream: HTTPStream) async throws -> HTTPResponse {
        guard let current = session, let id = request.parameter("sessionId"),
              id == current.offer.id.uuidString, let fileID = request.parameter("fileId"),
              let token = current.tokens[fileID], request.parameter("token") == token,
              let file = current.offer.files.first(where: { $0.id == fileID }), request.host == current.host,
              current.decision == nil else { throw HTTPFailure(403) }
        guard current.stream == nil, current.saved[fileID] == nil else { throw HTTPFailure(409) }
        guard request.length == file.size else { throw HTTPFailure(400) }

        let transferID = current.offer.id
        session?.stream = stream
        session?.currentFile = file
        if current.saved.isEmpty { session?.started = .now }
        session?.deadline?.cancel()
        session?.deadline = nil
        do {
            let target = current.conversation ? Self.chatStaging : await directory()
            guard session?.offer.id == transferID else { throw HTTPFailure(403) }
            session?.partial = try FileStore.Partial(directory: target, name: file.fileName, owner: owner)
            if let session { await updates(session.update(.running)) }
            if request.expectsContinue { try await stream.sendContinue() }
            var remaining = request.length
            while remaining > 0 {
                let batch = try await stream.bodyChunk(upTo: remaining)
                guard session?.offer.id == transferID, let partial = session?.partial else { throw HTTPFailure(403) }
                try partial.write(batch)
                remaining -= Int64(batch.count)
                session?.totalReceived += Int64(batch.count)
                if let current = session, Date.now.timeIntervalSince(current.lastUpdate) >= 0.2 {
                    session?.lastUpdate = .now
                    await updates(current.update(.running))
                }
            }
            guard session?.offer.id == transferID, let partial = session?.partial else { throw HTTPFailure(403) }
            let saved: URL?
            if current.conversation, let attachment {
                session?.committing = true
                try await attachment(partial.seal(), file, current.offer.device.fingerprint)
                session?.committing = false
                saved = nil
            } else {
                saved = try partial.finish()
            }
            session?.saved[fileID] = file.size
            if let saved { session?.savedFiles.append(saved) }
            session?.partial = nil
            session?.stream = nil
            session?.currentFile = nil
            if session?.saved.count == current.offer.files.count {
                await finish(transferID, phase: .complete(saved))
            } else {
                armIdleDeadline(for: transferID)
            }
            return HTTPResponse(status: 200)
        } catch {
            await finish(transferID, phase: .failed)
            throw error
        }
    }

    private func finish(_ id: UUID, phase: TransferUpdate.Phase) async {
        guard let current = session, current.offer.id == id else { return }
        session = nil
        if !current.saved.isEmpty {
            let now = Date.now
            completed = completed.filter { $0.value.expires > now }
            if completed.count >= 64, let oldest = completed.min(by: { $0.value.expires < $1.value.expires }) {
                completed.removeValue(forKey: oldest.key)
            }
            completed[id] = CompletedBatch(host: current.host, tokens: current.tokens,
                                           saved: current.saved, expires: now.addingTimeInterval(300))
        }
        current.deadline?.cancel()
        current.decision?.finish()
        current.partial?.discard()
        var update = current.update(phase)
        if case .complete = phase { update.savedFiles = current.savedFiles }
        await updates(update)
        await slot.release(id)
    }
}
