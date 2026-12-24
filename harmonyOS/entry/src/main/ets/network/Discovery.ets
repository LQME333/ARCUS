import { socket } from '@kit.NetworkKit';
import { DeviceInfo, HttpError, ipv4, MULTICAST, Peer, PORT, text, utf8, readDevice } from '../model/Protocol';
import { HttpClient } from './Http';

/** Devices remembered for direct probing; the oldest is forgotten first (stray or spoofed announcements). */
const KNOWN_LIMIT: number = 32;
/** This phone's own address while it shares its connection (personal hotspot). */
const HOTSPOT: string = '192.168.43.1';

export class Discovery {
  private udp?: socket.MulticastSocket;
  /** Bound to the hotspot address, so its multicast leaves through the hotspot; absent when there is no hotspot. */
  private shared?: socket.UDPSocket;
  private interval: number = -1;
  private peers: Map<string, Peer> = new Map();
  /** Every device seen since Arcus started, kept when it goes quiet: it is asked directly when multicast is lost. */
  private known: Map<string, Peer> = new Map();
  private lastProbe: number = 0;
  private investigating: Set<string> = new Set();
  private readonly identity: () => DeviceInfo;
  private readonly changed: (devices: Peer[]) => void;
  private readonly multicast: socket.NetAddress = { address: MULTICAST, port: PORT, family: 1 };

  constructor(identity: () => DeviceInfo, changed: (devices: Peer[]) => void) {
    this.identity = identity;
    this.changed = changed;
  }

  async start(): Promise<void> {
    if (this.udp) { return; }
    const udp = socket.constructMulticastSocketInstance();
    this.udp = udp;
    try {
      if (typeof udp.setReuseAddress === 'function') { udp.setReuseAddress(true); }
      // HarmonyOS binds the multicast port when joining the group.
      await udp.addMembership(this.multicast);
      await udp.setMulticastTTL(1);
      if (this.udp !== udp) { return; }
      udp.on('message', (message: socket.SocketMessageInfo): void => {
        this.receive(message).catch((): void => {});
      });
      this.interval = setInterval((): void => {
        this.announce().catch((): void => {
          if (this.udp === udp) { this.stop().catch((): void => {}); }
        });
        this.probeKnown(false).catch((): void => {});
      }, 5000);
      await this.announce();
      // Back from the background: ask the known devices at once, so they do not show as offline meanwhile.
      await Promise.race([this.probeKnown(true), new Promise<void>((resolve: () => void): void => {
        setTimeout(resolve, 1200);
      })]);
    } catch (_) {
      if (this.udp === udp) { await this.stop(); }
      throw new HttpError(500);
    }
  }

  async stop(): Promise<void> {
    const udp = this.udp;
    this.udp = undefined;
    clearInterval(this.interval);
    this.interval = -1;
    // The list stays: back within a few seconds (say, after viewing a photo) nobody looks offline for a moment.
    // tick() marks quiet devices offline after 15 s and drops them after 60 s.
    this.closeShared();
    if (udp) {
      try { udp.off('message'); } catch (_) {}
      await udp.close().catch((): void => {});
    }
  }

  async announce(request: boolean = true): Promise<void> {
    const udp = this.udp;
    if (!udp) { return; }
    const info = this.identity();
    info.announce = request;
    const data = utf8(JSON.stringify(info)).buffer as ArrayBuffer;
    const shared = await this.announceShared(udp, data);
    if (this.udp !== udp) { return; }
    try {
      await udp.send({ data, address: this.multicast });
    } catch (e) {
      // A hotspot without mobile data has no other network to announce on.
      if (!shared) { throw e as Error; }
    }
  }

  /**
   * While the phone is a hotspot, the system sends multicast over mobile data and the devices connected to it never
   * hear Arcus. They answer this copy over HTTP, which already works in both directions.
   */
  private async announceShared(udp: socket.MulticastSocket, data: ArrayBuffer): Promise<boolean> {
    let shared = this.shared;
    try {
      if (!shared) {
        shared = socket.constructUDPSocketInstance();
        // Fails when the address is not ours, that is, when the hotspot is off.
        await shared.bind({ address: HOTSPOT, port: 0, family: 1 });
        // Stopped meanwhile, or another announcement opened it first.
        if (this.udp !== udp || this.shared) { throw new HttpError(500); }
        this.shared = shared;
      }
      await shared.send({ data, address: this.multicast });
      return true;
    } catch (_) {
      if (this.shared === shared) { this.shared = undefined; }
      shared?.close().catch((): void => {});
      return false;
    }
  }

  private closeShared(): void {
    const shared = this.shared;
    this.shared = undefined;
    shared?.close().catch((): void => {});
  }

  private isSelf(fingerprint: string): boolean {
    return fingerprint === this.identity().fingerprint;
  }

  tick(): void {
    const now = Date.now();
    const devices: Peer[] = [];
    this.peers.forEach((peer: Peer, key: string): void => {
      const age = now - peer.lastSeen;
      if (age >= 60000) {
        this.peers.delete(key);
      } else {
        devices.push({ info: peer.info, host: peer.host, lastSeen: peer.lastSeen, online: age < 15000 });
      }
    });
    devices.sort((a: Peer, b: Peer): number => a.info.alias.localeCompare(b.info.alias));
    this.changed(devices);
  }

  remember(info: DeviceInfo, host: string): void {
    if (!ipv4(host) || this.isSelf(info.fingerprint)) { return; }
    this.peers.set(info.fingerprint, { info, host, lastSeen: Date.now(), online: true });
    this.known.delete(info.fingerprint);
    this.known.set(info.fingerprint, { info, host, lastSeen: Date.now(), online: true });
    if (this.known.size > KNOWN_LIMIT) {
      const oldest = this.known.keys().next();
      if (!oldest.done) { this.known.delete(oldest.value); }
    }
    this.tick();
  }

  /** Multicast often gets lost on Wi-Fi: ask the known devices that have been quiet for 9 s over HTTP. */
  private async probeKnown(now: boolean): Promise<void> {
    const time = Date.now();
    if (!this.udp || (!now && time - this.lastProbe < 9000)) { return; }
    this.lastProbe = time;
    const quiet: Peer[] = [];
    this.known.forEach((peer: Peer, key: string): void => {
      const current = this.peers.get(key);
      if (!current || time - current.lastSeen >= 9000) { quiet.push(peer); }
    });
    await Promise.all(quiet.map((peer: Peer): Promise<void> => this.probe(peer)));
  }

  private async probe(peer: Peer): Promise<void> {
    if (this.investigating.has(peer.host)) { return; }
    this.investigating.add(peer.host);
    try {
      const answer = text(await HttpClient.post(peer, 'register', JSON.stringify(this.identity()), 2500));
      const reply = readDevice(JSON.parse(answer) as DeviceInfo);
      if (reply.fingerprint === peer.info.fingerprint) { this.remember(reply, peer.host); }
    } catch (_) {
    } finally {
      this.investigating.delete(peer.host);
    }
  }

  private async receive(message: socket.SocketMessageInfo): Promise<void> {
    const udp = this.udp;
    if (!udp || message.message.byteLength > 4096) { return; }
    const info = readDevice(JSON.parse(text(new Uint8Array(message.message))) as DeviceInfo);
    const host = message.remoteInfo.address;
    if (this.isSelf(info.fingerprint) || !ipv4(host)) { return; }
    this.remember(info, host);
    if (info.announce) {
      try {
        await this.register({ info, host, lastSeen: Date.now(), online: true });
      } catch (_) {
        if (this.udp === udp) { await this.announce(false); }
      }
    }
  }

  async connectHost(host: string): Promise<void> {
    if (!ipv4(host)) { throw new HttpError(400); }
    // 53317 first; Arcus moves to 53319… when another app (often LocalSend) holds it.
    const ports: number[] = [PORT, 53319, 53320, 53321];
    for (let i = 0; i < ports.length; i++) {
      const endpointInfo = this.identity();
      endpointInfo.port = ports[i];
      const endpoint: Peer = { info: endpointInfo, host: host, lastSeen: Date.now(), online: true };
      try {
        const answer = text(await HttpClient.post(endpoint, 'register', JSON.stringify(this.identity()), 3000));
        const remote = readDevice(JSON.parse(answer) as DeviceInfo);
        if (this.isSelf(remote.fingerprint)) { throw new HttpError(400); }
        this.remember(remote, host);
        return;
      } catch (e) {
        if (i === ports.length - 1) { throw e as Error; }
      }
    }
  }

  private async register(peer: Peer): Promise<void> {
    if (this.investigating.has(peer.host)) { return; }
    this.investigating.add(peer.host);
    try {
      const answer = text(await HttpClient.post(peer, 'register', JSON.stringify(this.identity()), 3000));
      const reply = readDevice(JSON.parse(answer) as DeviceInfo);
      if (this.isSelf(reply.fingerprint) ||
        (peer.info.fingerprint !== reply.fingerprint)) {
        throw new HttpError(400);
      }
    } finally {
      this.investigating.delete(peer.host);
    }
  }
}
