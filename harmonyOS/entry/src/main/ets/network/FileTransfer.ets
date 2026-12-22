import { util } from '@kit.ArkTS';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import {
  CHUNK, DeviceInfo, FileInfo, HttpError, INSECURE, MAX_FILES, Offer, Peer, Phase, Prepare, Prepared,
  ReceivedFile, ROOT, Transfer, UPLOAD_CHUNK, UploadReceipt, WRITE_BATCH, readDevice, safeName, text, utf8, validName
} from '../model/Protocol';
import { read, write } from '../workers/FileIO';
import { ClientCertificate } from './Certificate';
import { HttpClient, HttpStream, Request } from './Http';
import { Tcp } from './Tcp';

interface Partial {
  file: fs.File;
  id: string;
  path: string;
  bytes: number;
  confirmed: number;
}

interface Incoming {
  offer: Offer;
  host: string;
  files: Map<string, FileInfo>;
  tokens: Record<string, string>;
  saved: Map<string, number>;
  chunkSize?: number;
  autoSaveDirectory: string;
  conversation: boolean;
  decision?: (accept: boolean) => void;
  deadline: number;
  /** Uploads in progress and unfinished files, by file: LocalSend sends several at the same time. */
  streams: Map<string, HttpStream>;
  partials: Map<string, Partial>;
  transfer?: Transfer;
  lastUpdate: number;
  cancelled: boolean;
  finishing: boolean;
  committing: number;
}

interface CompletedBatch {
  host: string;
  tokens: Record<string, string>;
  saved: Map<string, number>;
  expires: number;
}

interface StoredFile {
  file: ReceivedFile;
  modified: number;
}

interface Outgoing {
  id: string;
  cancelled: boolean;
  wire?: Tcp;
}

interface SelectedFile {
  uri: string;
  info: FileInfo;
}

interface Events {
  identity: () => DeviceInfo;
  discovered: (info: DeviceInfo, address: string) => void;
  approval: (offer?: Offer) => void;
  progress: (update: Transfer) => void;
  autoSaveDirectory: () => string;
  received: (file: ReceivedFile, autoSaveDirectory: string) => void;
  chatAttachment: (path: string, file: FileInfo, peer: string) => Promise<void>;
  running: (running: boolean) => Promise<void>;
  idle?: () => void;
  foreground: () => boolean;
  batchName: (count: number) => string;
}

export class FileTransfer {
  private readonly events: Events;
  private readonly directory: string;
  private readonly legacyDirectory?: string;
  private readonly staging: string;
  private readonly completed: Map<string, CompletedBatch> = new Map();
  private incoming?: Incoming;
  private outgoing?: Outgoing;

  constructor(directory: string, events: Events, legacyDirectory?: string) {
    this.directory = directory;
    this.legacyDirectory = legacyDirectory;
    this.staging = directory + '.staging';
    this.events = events;
    this.recoverStaging();
  }

  listReceived(): ReceivedFile[] {
    const files: StoredFile[] = [];
    this.collectReceived(this.directory, false, files);
    if (this.legacyDirectory) { this.collectReceived(this.legacyDirectory, true, files); }
    files.sort((a: StoredFile, b: StoredFile): number =>
      b.modified - a.modified || a.file.name.localeCompare(b.file.name));
    return files.map((entry: StoredFile): ReceivedFile => entry.file);
  }

  private collectReceived(directory: string, legacy: boolean, files: StoredFile[]): void {
    let names: string[];
    try { names = fs.listFileSync(directory); } catch (_) { return; }
    for (const name of names) {
      if (name === '.' || name === '..' || name.includes('/') ||
        (legacy && name.startsWith('.') && name.endsWith('.part'))) { continue; }
      const path = directory + '/' + name;
      try {
        const stat = fs.statSync(path);
        if (stat.isFile()) { files.push({ file: { id: path, name, path, type: mimeType(name) }, modified: stat.mtime }); }
      } catch (_) {}
    }
  }

  private recoverStaging(): void {
    let names: string[];
    try { names = fs.listFileSync(this.staging); } catch (_) { return; }
    for (const name of names) {
      if (/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.part$/i.test(name)) {
        try { fs.unlinkSync(this.staging + '/' + name); } catch (_) {}
      }
    }
  }

  get active(): boolean {
    return this.incoming !== undefined || this.outgoing !== undefined;
  }

  async handle(request: Request, stream: HttpStream): Promise<void> {
    if (request.route === ROOT + 'register') {
      const body = await stream.metadata(request);
      let info: DeviceInfo;
      try { info = readDevice(JSON.parse(body) as DeviceInfo); } catch (_) { throw new HttpError(400); }
      if (!this.events.foreground()) { throw new HttpError(400); }
      this.events.discovered(info, request.host);
      await stream.respond(200, utf8(JSON.stringify(this.events.identity())));
    } else if (request.route === ROOT + 'prepare-upload') {
      await this.prepare(request, stream);
    } else if (request.route === ROOT + 'upload') {
      await this.receive(request, stream);
    } else if (request.route === ROOT + 'upload-status') {
      if (!await stream.isEmpty(request)) { throw new HttpError(400); }
      const receipt = this.uploadStatus(request);
      await stream.respond(200, utf8(JSON.stringify(receipt)));
    } else if (request.route === ROOT + 'cancel') {
      const empty = await stream.isEmpty(request);
      const session = this.incoming;
      if (!session || session.offer.id !== request.query.get('sessionId') ||
        session.host !== request.host || !empty) { throw new HttpError(400); }
      this.cancel(session.offer.id);
      await stream.respond(200);
    } else {
      throw new HttpError(404);
    }
  }

  private async prepare(request: Request, stream: HttpStream): Promise<void> {
    const body = await stream.metadata(request);
    let payload: Prepare;
    try { payload = JSON.parse(body) as Prepare; } catch (_) { throw new HttpError(400); }
    if (!payload || !payload.info || !payload.files ||
      typeof payload.files !== 'object' || Array.isArray(payload.files)) { throw new HttpError(400); }
    readDevice(payload.info);
    const ids = Object.keys(payload.files);
    if (ids.length < 1 || ids.length > MAX_FILES) { throw new HttpError(400); }
    const files = new Map<string, FileInfo>();
    const tokens: Record<string, string> = {};
    let total = 0;
    for (const id of ids) {
      const file = payload.files[id];
      if (!/^[a-zA-Z0-9-]{1,128}$/.test(id) || !file || file.id !== id || !validName(file.fileName) ||
        !Number.isSafeInteger(file.size) || file.size < 0 || typeof file.fileType !== 'string') {
        throw new HttpError(400);
      }
      total += file.size;
      if (!Number.isSafeInteger(total)) { throw new HttpError(400); }
      files.set(id, file);
      tokens[id] = util.generateRandomUUID();
    }
    if (!this.events.foreground()) { throw new HttpError(403); }
    if (this.active) { throw new HttpError(409); }

    const offer: Offer = {
      id: util.generateRandomUUID(), info: payload.info, count: ids.length,
      firstName: payload.files[ids[0]].fileName, total
    };
    const conversation = payload.arcusChat === true && payload.info.arcusChat === true;
    const session: Incoming = {
      offer, host: request.host, files, tokens, saved: new Map<string, number>(), lastUpdate: 0,
      autoSaveDirectory: conversation ? '' : this.events.autoSaveDirectory(), conversation,
      chunkSize: payload.arcusChunked === true ? UPLOAD_CHUNK : undefined, deadline: -1, cancelled: false,
      finishing: false, committing: 0,
      streams: new Map<string, HttpStream>(), partials: new Map<string, Partial>()
    };
    this.incoming = session;
    if (session.conversation) {
      this.events.discovered(payload.info, request.host);
    } else if (session.autoSaveDirectory === '') {
      const accepted = await new Promise<boolean>((resolve: (accept: boolean) => void): void => {
        session.decision = resolve;
        session.deadline = setTimeout((): void => this.decide(offer.id, false), 60000);
        this.events.approval(offer);
        stream.wire.onEnd((): void => this.cancel(offer.id));
      });
      stream.wire.onEnd();
      if (!accepted || session.cancelled || !this.events.foreground()) {
        await this.finishIncoming(session, Phase.Rejected);
        throw new HttpError(403);
      }
    }

    this.armIdleDeadline(session);
    const response: Prepared = {
      sessionId: offer.id, files: tokens, arcusChunkSize: session.chunkSize, arcusReceipts: true
    };
    try {
      await stream.respond(200, utf8(JSON.stringify(response)));
    } catch (_) {
      await this.finishIncoming(session, Phase.Cancelled);
      throw new HttpError(500);
    }
  }

  private uploadStatus(request: Request): UploadReceipt {
    const id = request.query.get('sessionId');
    const file = request.query.get('fileId');
    const token = request.query.get('token');
    if (!id || !file || !token) { throw new HttpError(400); }
    const session = this.incoming;
    if (session && session.offer.id === id && session.host === request.host && session.tokens[file] === token) {
      const saved = session.saved.get(file);
      if (saved !== undefined) { return { offset: saved, complete: true }; }
      const partial = session.partials.get(file);
      if (partial && partial.confirmed > 0) {
        return { offset: partial.confirmed, complete: false };
      }
    }
    const completed = this.completed.get(id);
    if (completed && completed.expires > Date.now() && completed.host === request.host &&
      completed.tokens[file] === token) {
      const saved = completed.saved.get(file);
      if (saved !== undefined) { return { offset: saved, complete: true }; }
    }
    throw new HttpError(404);
  }

  private armIdleDeadline(session: Incoming): void {
    clearTimeout(session.deadline);
    session.deadline = setTimeout((): void => this.cancel(session.offer.id), 30000);
  }

  decide(id: string, accept: boolean): void {
    const session = this.incoming;
    if (!session || session.offer.id !== id || !session.decision) { return; }
    clearTimeout(session.deadline);
    const decision = session.decision;
    session.decision = undefined;
    this.events.approval();
    decision(accept);
  }

  onBackground(): void {
    const active = this.incoming;
    if (active?.decision) { this.decide(active.offer.id, false); }
    else if (active && !active.transfer && active.autoSaveDirectory === '') { this.cancel(active.offer.id); }
  }

  cancel(id: string): void {
    const incoming = this.incoming;
    const outgoing = this.outgoing;
    if (incoming && incoming.offer.id === id && !incoming.cancelled && !incoming.finishing && incoming.committing === 0) {
      incoming.cancelled = true;
      clearTimeout(incoming.deadline);
      if (incoming.decision) { this.decide(id, false); }
      else if (incoming.streams.size > 0) { this.closeStreams(incoming); }
      else { this.finishIncoming(incoming, Phase.Cancelled).catch((): void => {}); }
    } else if (outgoing && outgoing.id === id) {
      outgoing.cancelled = true;
      outgoing.wire?.close();
    }
  }

  private closeStreams(session: Incoming): void {
    session.streams.forEach((stream: HttpStream): void => stream.wire.close());
  }

  private discard(session: Incoming, id: string): void {
    const partial = session.partials.get(id);
    if (!partial) { return; }
    session.partials.delete(id);
    try { fs.closeSync(partial.file); } catch (_) {}
    try { fs.unlinkSync(partial.path); } catch (_) {}
  }

  private async finishIncoming(session: Incoming, phase: Phase): Promise<void> {
    if (this.incoming !== session || session.finishing) { return; }
    session.finishing = true;
    clearTimeout(session.deadline);
    // A file still being written is closed and deleted by its own upload, which ends now.
    this.closeStreams(session);
    Array.from(session.partials.keys()).filter((id: string): boolean => !session.streams.has(id))
      .forEach((id: string): void => this.discard(session, id));

    if (session.saved.size > 0) {
      const now = Date.now();
      this.completed.forEach((batch: CompletedBatch, id: string): void => {
        if (batch.expires <= now) { this.completed.delete(id); }
      });
      if (this.completed.size >= 64) {
        const oldest = this.completed.keys().next();
        if (!oldest.done) { this.completed.delete(oldest.value); }
      }
      this.completed.set(session.offer.id, {
        host: session.host, tokens: session.tokens, saved: session.saved, expires: now + 300000
      });
    }

    const transfer = session.transfer;
    try {
      if (transfer) {
        transfer.phase = phase;
        this.events.progress(transfer);
        await this.events.running(false);
      }
    } finally {
      this.incoming = undefined;
      this.events.idle?.();
    }
  }

  private openPartial(file: FileInfo): Partial {
    if (!fs.accessSync(this.directory)) { fs.mkdirSync(this.directory, true); }
    if (!fs.accessSync(this.staging)) { fs.mkdirSync(this.staging, true); }
    const path = this.staging + '/' + util.generateRandomUUID() + '.part';
    const handle = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.NOFOLLOW);
    return { file: handle, id: file.id, path, bytes: 0, confirmed: 0 };
  }

  private async receive(request: Request, stream: HttpStream): Promise<void> {
    const session = this.incoming;
    const fileID = request.query.get('fileId');
    if (!session || session.decision || session.cancelled || session.finishing || !fileID || session.offer.id !== request.query.get('sessionId') ||
      session.host !== request.host) { throw new HttpError(403); }
    const file = session.files.get(fileID);
    if (!file || session.tokens[fileID] !== request.query.get('token')) { throw new HttpError(403); }
    const chunkSize = session.chunkSize;
    // Arcus sends one file after another in confirmed steps; other apps may send all of them at once.
    if (session.streams.has(fileID) || session.saved.has(fileID) || (chunkSize !== undefined &&
      (session.streams.size > 0 || (session.partials.size > 0 && !session.partials.has(fileID))))) {
      throw new HttpError(409);
    }

    const offset = session.partials.get(fileID)?.bytes ?? 0;
    const givenOffset = request.query.get('arcusOffset');
    const expected = chunkSize === undefined ? file.size : Math.min(chunkSize, file.size - offset);
    const expectedOffset = chunkSize === undefined ? undefined : String(offset);
    if (givenOffset !== expectedOffset ||
      (!request.chunked && request.length !== expected)) { throw new HttpError(400); }

    session.streams.set(fileID, stream);
    clearTimeout(session.deadline);
    if (chunkSize === undefined) { stream.wire.expectFile(); }
    try {
      if (!session.transfer) {
        session.transfer = {
          id: session.offer.id, peer: session.offer.info.fingerprint, name: file.fileName,
          total: session.offer.total, bytes: 0, phase: Phase.Running, started: Date.now(),
          incomingChat: session.conversation
        };
        this.events.progress(session.transfer);
        await this.events.running(true);
      }
      const transfer = session.transfer;
      transfer.name = file.fileName;
      if (session.cancelled || session.finishing) { throw new HttpError(403); }
      const partial = session.partials.get(fileID) ?? this.openPartial(file);
      session.partials.set(fileID, partial);
      if (request.expectsContinue) { await stream.continue(); }
      const end = offset + expected;
      // A body in pieces is read to its end mark: it must be neither shorter nor longer than announced.
      let more = request.chunked || partial.bytes < end;
      while (more && !session.cancelled && !session.finishing) {
        // Everything that came during the last write goes into the next one: the further behind, the larger it is.
        const blocks: Uint8Array[] = [];
        let size = 0;
        do {
          const block = request.chunked ? await stream.piece(CHUNK) : await stream.read(end - partial.bytes - size);
          size += block.length;
          if (partial.bytes + size > end) { throw new HttpError(400); }
          if (block.length > 0) { blocks.push(block); }
          more = request.chunked ? block.length > 0 : partial.bytes + size < end;
        } while (more && size < WRITE_BATCH && stream.ready);
        await write(partial.file.fd, partial.bytes, blocks);
        partial.bytes += size;
        transfer.bytes += size;
        if (Date.now() - session.lastUpdate >= 200) {
          session.lastUpdate = Date.now();
          this.events.progress(transfer);
        }
      }
      if (session.cancelled || session.finishing) { throw new HttpError(403); }
      if (partial.bytes !== end) { throw new HttpError(400); }
      if (partial.bytes === file.size) {
        if (session.conversation) {
          session.committing++;
          fs.closeSync(partial.file);
          try {
            await this.events.chatAttachment(partial.path, file, session.offer.info.fingerprint);
          } finally {
            session.partials.delete(fileID);
            await fs.unlink(partial.path).catch((): void => {});
            session.committing--;
          }
        } else {
          const saved = this.availableName(file.fileName);
          fs.renameSync(partial.path, saved);
          session.partials.delete(fileID);
          try { fs.closeSync(partial.file); } catch (_) {}
          this.events.received({ id: saved, name: saved.slice(this.directory.length + 1),
            path: saved, type: file.fileType }, session.autoSaveDirectory);
        }
        session.saved.set(fileID, file.size);
      } else {
        partial.confirmed = end;
      }
      if (session.saved.size === session.files.size) {
        await stream.respond(200);
        if (session.offer.count > 1) { transfer.name = this.events.batchName(session.offer.count); }
        await this.finishIncoming(session, Phase.Complete);
      } else {
        // Release the request before acknowledging it, so the next chunk can start at once.
        session.streams.delete(fileID);
        if (session.streams.size === 0) { this.armIdleDeadline(session); }
        await stream.respond(200);
      }
    } catch (error) {
      if (session.streams.get(fileID) === stream) {
        this.discard(session, fileID);
        session.streams.delete(fileID);
        // Everything arrived and only the last answer could not be sent: the files are here.
        await this.finishIncoming(session, session.saved.size === session.files.size ? Phase.Complete :
          session.cancelled ? Phase.Cancelled : Phase.Failed);
      }
      throw error instanceof HttpError ? error : new HttpError(500);
    }
  }

  private availableName(name: string): string {
    const extensionIndex = name.lastIndexOf('.');
    const ext = extensionIndex > 0 ? name.slice(extensionIndex) : '';
    const base = extensionIndex > 0 ? name.slice(0, extensionIndex) : name;
    for (let number = 0; number < 10000; number++) {
      const file = number === 0 ? name : base + ' (' + number + ')' + ext;
      const target = this.directory + '/' + file;
      if (!fs.accessSync(target) &&
        (!this.legacyDirectory || !fs.accessSync(this.legacyDirectory + '/' + file))) { return target; }
    }
    throw new HttpError(500);
  }

  /** Sends the files and returns how it ended; sent() is called for each file the other device has. */
  async send(uris: string[], peer: Peer, sent?: (uri: string, file: FileInfo) => void, conversation: boolean = false):
    Promise<Phase> {
    if (uris.length < 1 || uris.length > MAX_FILES) { throw new HttpError(400); }
    const id = util.generateRandomUUID();
    const name = uris.length === 1 ? new fileUri.FileUri(uris[0]).name : this.events.batchName(uris.length);
    const transfer: Transfer = {
      id, peer: peer.info.fingerprint, name, total: 0, bytes: 0, started: Date.now(), phase: Phase.Waiting
    };
    if (this.active) {
      transfer.phase = Phase.Busy;
      this.events.progress(transfer);
      return transfer.phase;
    }
    const outgoing: Outgoing = { id, cancelled: false };
    this.outgoing = outgoing;
    let remote: string | undefined;
    let running = false;
    try {
      const selection: SelectedFile[] = [];
      const payload: Prepare = { info: this.events.identity(), files: {}, arcusChunked: true };
      if (conversation) { payload.arcusChat = true; }
      for (const uri of uris) {
        const metadata = this.fileInfo(uri);
        selection.push({ uri, info: metadata });
        payload.files[metadata.id] = metadata;
        transfer.total += metadata.size;
        if (!Number.isSafeInteger(transfer.total)) { throw new HttpError(400); }
      }
      this.events.progress(transfer);
      // From the start: a background task cannot begin once Arcus is in the background, and the user may leave
      // while the other device is still deciding.
      running = true;
      await this.events.running(true);
      try { payload.info = await ClientCertificate.introduce(payload.info, peer); }
      catch (_) { throw new HttpError(INSECURE); }
      const metadata = utf8(JSON.stringify(payload));
      const prepare = await HttpClient.connect(peer, 'prepare-upload', metadata.length);
      outgoing.wire = prepare.wire;
      let result: Prepared;
      try {
        if (outgoing.cancelled) { throw new HttpError(403); }
        await prepare.wire.send(metadata);
        result = JSON.parse(text(await prepare.reply())) as Prepared;
      } finally {
        prepare.wire.close();
      }
      remote = result.sessionId;
      const chunkSize = result.arcusChunkSize;
      if (!remote || (chunkSize !== undefined &&
        (!Number.isInteger(chunkSize) || chunkSize < 1 || chunkSize > UPLOAD_CHUNK))) { throw new HttpError(400); }
      if (outgoing.cancelled) { throw new HttpError(403); }
      // In LocalSend the other person can leave files out: only the ones with a token are wanted.
      if (!result.files) { throw new HttpError(500); }
      const wanted = selection.filter((item: SelectedFile): boolean => result.files[item.info.id] !== undefined);
      if (wanted.length === 0) { throw new HttpError(204); }
      transfer.total = wanted.reduce((sum: number, item: SelectedFile): number => sum + item.info.size, 0);
      transfer.phase = Phase.Running;
      transfer.started = Date.now();
      this.events.progress(transfer);
      for (const item of wanted) {
        const token = result.files[item.info.id];
        if (!token) { throw new HttpError(500); }
        const query = '?sessionId=' + encodeURIComponent(remote) +
          '&fileId=' + encodeURIComponent(item.info.id) + '&token=' + encodeURIComponent(token);
        transfer.name = item.info.fileName;
        await this.sendFile(item, peer, query, chunkSize, result.arcusReceipts === true, outgoing, transfer);
        sent?.(item.uri, item.info);
      }
      transfer.phase = wanted.length < selection.length ? Phase.Partial : Phase.Complete;
    } catch (error) {
      if (remote) {
        await HttpClient.post(peer, 'cancel?sessionId=' + encodeURIComponent(remote), undefined, 3000)
          .catch((): void => {});
      }
      if (outgoing.cancelled) { transfer.phase = Phase.Cancelled; }
      else if (error instanceof HttpError && error.status === 403) { transfer.phase = Phase.Rejected; }
      else if (error instanceof HttpError && error.status === 204) { transfer.phase = Phase.Nothing; }
      else if (error instanceof HttpError && error.status === 401) { transfer.phase = Phase.Pin; }
      else if (error instanceof HttpError && error.status === INSECURE) { transfer.phase = Phase.Insecure; }
      else if (error instanceof HttpError && error.status === 429) { transfer.phase = Phase.TooMany; }
      else if (error instanceof HttpError && error.status === 409) { transfer.phase = Phase.Busy; }
      else { transfer.phase = Phase.Failed; }
    } finally {
      transfer.name = name;
      this.events.progress(transfer);
      try { if (running) { await this.events.running(false); } }
      finally {
        this.outgoing = undefined;
        this.events.idle?.();
      }
    }
    return transfer.phase;
  }

  private fileInfo(uri: string): FileInfo {
    const name = safeName(new fileUri.FileUri(uri).name);
    if (!validName(name)) { throw new HttpError(400); }
    const file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      const stat = fs.statSync(file.fd);
      if (!stat.isFile() || !Number.isSafeInteger(stat.size) || stat.size < 0) { throw new HttpError(400); }
      return { id: util.generateRandomUUID(), fileName: name, size: stat.size, fileType: mimeType(name) };
    } finally {
      fs.closeSync(file);
    }
  }

  private async confirmUpload(peer: Peer, query: string, expected: UploadReceipt, outgoing: Outgoing): Promise<boolean> {
    for (const delay of [0, 250, 750, 1500]) {
      if (delay > 0) {
        await new Promise<void>((resolve: () => void): void => { setTimeout((): void => resolve(), delay); });
      }
      if (outgoing.cancelled) { return false; }
      try {
        const answer = await HttpClient.post(peer, 'upload-status' + query, undefined, 2000);
        const receipt = JSON.parse(text(answer)) as UploadReceipt;
        if (!outgoing.cancelled && receipt.offset === expected.offset && receipt.complete === expected.complete) {
          return true;
        }
      } catch (_) {}
    }
    return false;
  }

  private async sendFile(item: SelectedFile, peer: Peer, query: string, chunkSize: number | undefined,
    receipts: boolean, outgoing: Outgoing, transfer: Transfer): Promise<void> {
    const file = fs.openSync(item.uri, fs.OpenMode.READ_ONLY);
    const size = item.info.size;
    let offset = 0;
    let lastUpdate = 0;
    try {
      do {
        if (outgoing.cancelled) { throw new HttpError(403); }
        const length = chunkSize === undefined ? size : Math.min(chunkSize, size - offset);
        const route = 'upload' + query;
        const path = chunkSize === undefined ? route : route + '&arcusOffset=' + offset;
        const upload = await HttpClient.connect(peer, path, length, item.info.fileType);
        outgoing.wire = upload.wire;
        const end = offset + length;
        try {
          while (offset < end && !outgoing.cancelled) {
            const bytes = await read(file.fd, offset, Math.min(CHUNK, end - offset));
            if (bytes.length === 0 || outgoing.cancelled) { throw new HttpError(400); }
            await upload.wire.send(bytes);
            offset += bytes.length;
            transfer.bytes += bytes.length;
            if (Date.now() - lastUpdate >= 200) {
              lastUpdate = Date.now();
              this.events.progress(transfer);
            }
          }
          if (outgoing.cancelled) { throw new HttpError(403); }
          await upload.reply();
        } catch (error) {
          const expected: UploadReceipt = { offset: end, complete: end === size };
          if (!receipts || outgoing.cancelled || !await this.confirmUpload(peer, query, expected, outgoing)) {
            throw error instanceof HttpError ? error : new HttpError(500);
          }
          transfer.bytes += end - offset;
          offset = end;
        } finally {
          upload.wire.close();
        }
      } while (offset < size);
    } finally {
      try { fs.closeSync(file); } catch (_) {}
    }
  }
}
export function mimeType(name: string): string {
  const dot = name.lastIndexOf('.');
  const extension = dot >= 0 ? name.slice(dot + 1).toLowerCase() : '';
  const formats: Map<string, string> = new Map<string, string>([
    ['png', 'image/png'], ['jpg', 'image/jpeg'], ['jpeg', 'image/jpeg'], ['jpe', 'image/jpeg'], ['jfif', 'image/jpeg'],
    ['heic', 'image/heic'], ['heif', 'image/heif'], ['avif', 'image/avif'], ['bmp', 'image/bmp'], ['tif', 'image/tiff'],
    ['tiff', 'image/tiff'], ['gif', 'image/gif'], ['webp', 'image/webp'], ['mp4', 'video/mp4'], ['m4v', 'video/x-m4v'],
    ['mov', 'video/quicktime'], ['mkv', 'video/x-matroska'], ['webm', 'video/webm'], ['3gp', 'video/3gpp'],
    ['mp3', 'audio/mpeg'], ['m4a', 'audio/mp4'], ['aac', 'audio/aac'], ['wav', 'audio/wav'], ['flac', 'audio/flac'],
    ['pdf', 'application/pdf'], ['txt', 'text/plain'], ['zip', 'application/zip']
  ]);
  return formats.get(extension) ?? 'application/octet-stream';
}
