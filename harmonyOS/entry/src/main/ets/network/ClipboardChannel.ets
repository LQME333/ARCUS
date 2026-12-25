import { CHAT } from '../common/Edition';
import { socket } from '@kit.NetworkKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { CLIPBOARD_PORT, DeviceInfo, HttpError, Peer, text, utf8 } from '../model/Protocol';
import { Tcp } from './Tcp';

const LIMIT: number = 1024 * 1024;
const BACKOFF: number[] = [1000, 2000, 5000, 10000];

interface Message {
  type: string;
  fingerprint?: string;
  alias?: string;
  content?: string;
  hash?: string;
  timestamp?: number;
}

interface Payload {
  body: Uint8Array;
  truncated: boolean;
}

export enum ClipboardResult {
  Sent,
  Truncated,
  Unavailable
}

function hash(content: string): string {
  const md = cryptoFramework.createMd('SHA256');
  md.updateSync({ data: utf8(content) });
  const bytes = md.digestSync().data.subarray(0, 8);
  let digest = '';
  bytes.forEach((byte: number): void => { digest += byte.toString(16).padStart(2, '0'); });
  return digest;
}

function messageFor(content: string, timestamp: number): Uint8Array {
  const value: Message = { type: 'clipboard', content, hash: hash(content), timestamp };
  return utf8(JSON.stringify(value));
}

function payload(content: string): Payload {
  const timestamp = Date.now();
  if (content.length <= LIMIT) {
    const body = messageFor(content, timestamp);
    if (body.length <= LIMIT) { return { body, truncated: false }; }
  }
  let best = messageFor('', timestamp);
  let left = 0;
  let right = Math.min(content.length, LIMIT);
  while (left <= right) {
    const middle = Math.floor((left + right) / 2);
    const following = content.charCodeAt(middle);
    const end = following >= 0xdc00 && following <= 0xdfff ? Math.max(0, middle - 1) : middle;
    const candidate = messageFor(content.slice(0, end), timestamp);
    if (candidate.length <= LIMIT) {
      best = candidate;
      left = middle + 1;
    } else {
      right = middle - 1;
    }
  }
  return { body: best, truncated: true };
}

async function read(wire: Tcp, count: number, timeout: number): Promise<Uint8Array> {
  const output = new Uint8Array(count);
  for (let offset = 0; offset < count;) {
    const bytes = await wire.chunk(count - offset, timeout);
    output.set(bytes, offset);
    offset += bytes.length;
  }
  return output;
}

async function readFrame(wire: Tcp, timeout: number): Promise<Message> {
  const size = (await read(wire, 4, timeout)).reduce((acc: number, byte: number): number => acc * 256 + byte, 0);
  if (size < 1 || size > LIMIT) { throw new HttpError(400); }
  return JSON.parse(text(await read(wire, size, 5000))) as Message;
}

async function sendFrame(wire: Tcp, body: Uint8Array): Promise<void> {
  const packet = new Uint8Array(body.length + 4);
  new DataView(packet.buffer).setUint32(0, body.length, false);
  packet.set(body, 4);
  await wire.send(packet);
}

export class ClipboardChannel {
  private readonly identity: () => DeviceInfo;
  private readonly received: (value: string) => Promise<void>;
  private active: boolean = false;
  private enabled: boolean = false;
  private server?: socket.TCPSocketServer;
  private peers: Map<string, Peer> = new Map();
  private connected: Map<string, Tcp> = new Map();
  private links: Set<Tcp> = new Set();
  private pending: Map<string, Peer> = new Map();
  private retries: Map<string, number> = new Map();
  private failures: Map<string, number> = new Map();
  private epoch: number = 0;

  constructor(identity: () => DeviceInfo, received: (value: string) => Promise<void>) {
    this.identity = identity;
    this.received = received;
  }

  setEnabled(value: boolean): void { this.enabled = value; }

  async start(): Promise<void> {
    if (this.server) { return; }
    this.active = true;
    const server = socket.constructTCPSocketServerInstance();
    this.server = server;
    server.on('connect', (connection: socket.TCPSocketConnection): void => {
      const wire = Tcp.accept(connection);
      this.links.add(wire);
      connection.getRemoteAddress().then((address: socket.NetAddress): void => {
        this.run(wire, address.address).catch((): void => {});
      }).catch((): void => { this.drop(wire); });
    });
    try {
      await server.listen({ address: '0.0.0.0', port: CLIPBOARD_PORT, family: 1 });
      const address = await server.getLocalAddress();
      if (address.port !== CLIPBOARD_PORT) { throw new HttpError(500); }
      await server.setExtraOptions({ keepAlive: true, TCPNoDelay: true });
    } catch (_) {
      if (this.server === server) { await this.stop(); }
      throw new HttpError(500);
    }
  }

  async stop(): Promise<void> {
    this.active = false;
    this.epoch++;
    this.retries.forEach((timer: number): void => clearTimeout(timer));
    this.retries.clear();
    this.failures.clear();
    this.links.forEach((wire: Tcp): void => wire.close());
    this.links.clear();
    this.connected.clear();
    this.pending.clear();
    this.peers.clear();
    const server = this.server;
    this.server = undefined;
    if (server) {
      server.off('connect');
      await server.close().catch((): void => {});
    }
  }

  update(peers: Peer[]): void {
    const oldPeers = this.peers;
    this.peers = new Map<string, Peer>();
    for (const peer of peers) {
      if (peer.online) { this.peers.set(peer.info.fingerprint, peer); }
    }
    oldPeers.forEach((old: Peer, id: string): void => {
      if (this.peers.get(id)?.host === old.host) { return; }
      const wire = this.connected.get(id);
      if (wire) { this.drop(wire, id, false); }
      this.pending.delete(id);
      const timer = this.retries.get(id);
      if (timer !== undefined) { clearTimeout(timer); }
      this.retries.delete(id);
      this.failures.delete(id);
    });
    this.peers.forEach((peer: Peer): void => this.connect(peer));
  }

  private connect(peer: Peer): void {
    const id = peer.info.fingerprint;
    if (!this.active || this.identity().fingerprint >= id ||
      this.connected.has(id) || this.pending.has(id) || this.retries.has(id)) { return; }
    this.pending.set(id, peer);
    const epoch = this.epoch;
    Tcp.connect(peer.host, CLIPBOARD_PORT, 4000, true).then((wire: Tcp): void => {
      if (!this.active || this.epoch !== epoch || this.pending.get(id) !== peer) {
        wire.close();
        return;
      }
      this.links.add(wire);
      this.run(wire, peer.host, peer).catch((): void => {});
    }).catch((): void => {
      if (this.epoch === epoch && this.pending.get(id) === peer) {
        this.pending.delete(id);
        this.retry(id);
      }
    });
  }

  private async run(wire: Tcp, host: string, attempted?: Peer): Promise<void> {
    const me = this.identity();
    const expected = attempted?.info.fingerprint;
    let id = expected;
    try {
      const outgoing: Message = { type: 'hello', fingerprint: me.fingerprint, alias: me.alias };
      await sendFrame(wire, utf8(JSON.stringify(outgoing)));
      const hello = await readFrame(wire, 5000);
      const other = hello.fingerprint;
      if (!this.active || !this.links.has(wire) || hello.type !== 'hello' || !other ||
        this.peers.get(other)?.host !== host || this.connected.has(other) ||
        (expected ? expected !== other || me.fingerprint >= other ||
          this.pending.get(expected) !== attempted : other >= me.fingerprint)) {
        throw new HttpError(400);
      }
      id = other;
      this.pending.delete(id);
      this.failures.delete(id);
      this.connected.set(id, wire);
      while (this.active && this.links.has(wire)) {
        const update = await readFrame(wire, 0);
        if (this.enabled && this.connected.get(id) === wire && update?.type === 'clipboard' &&
          typeof update.content === 'string' && hash(update.content) === update.hash) {
          await this.received(update.content);
        }
      }
    } finally {
      if (expected && this.pending.get(expected) === attempted) { this.pending.delete(expected); }
      this.drop(wire, id, expected === undefined || !this.pending.has(expected));
    }
  }

  private drop(wire: Tcp, id?: string, retry: boolean = true): void {
    if (!this.links.delete(wire)) { return; }
    wire.close();
    if (!id) { return; }
    if (this.connected.get(id) === wire) { this.connected.delete(id); }
    if (retry) { this.retry(id); }
  }

  private retry(id: string): void {
    if (!this.active || !this.peers.has(id) || this.retries.has(id) || this.connected.has(id) ||
      this.pending.has(id) || this.identity().fingerprint >= id) { return; }
    const index = this.failures.get(id) ?? 0;
    this.failures.set(id, Math.min(BACKOFF.length - 1, index + 1));
    const timer = setTimeout((): void => {
      this.retries.delete(id);
      const peer = this.peers.get(id);
      if (peer) { this.connect(peer); }
    }, BACKOFF[index]);
    this.retries.set(id, timer);
  }

  async send(content: string, target?: string): Promise<ClipboardResult> {
    if (!this.active || !this.enabled) { return ClipboardResult.Unavailable; }
    const frame = payload(content);
    let delivered = false;
    for (const entry of this.connected.entries()) {
      const id = entry[0];
      const wire = entry[1];
      if (!this.enabled || !this.active) { break; }
      // Without a chat this is the only way to send text, so phones and tablets that sync get it too.
      if (target ? target !== id : CHAT && this.peers.get(id)?.info.deviceType !== 'desktop') { continue; }
      try {
        await sendFrame(wire, frame.body);
        delivered = true;
      } catch (_) {
        this.drop(wire, id);
      }
    }
    if (!delivered) { return ClipboardResult.Unavailable; }
    return frame.truncated ? ClipboardResult.Truncated : ClipboardResult.Sent;
  }
}
