import { socket } from '@kit.NetworkKit';
import { DeviceInfo, HttpError, ipv4, MULTICAST, Peer, PORT, text, utf8, validDevice } from '../model/Protocol';
import { HttpClient } from './Http';

export class Discovery {
  private udp?: socket.MulticastSocket;
  private interval: number = -1;
  private peers: Map<string, Peer> = new Map();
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
      }, 5000);
      await this.announce();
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
    this.peers.clear();
    this.changed([]);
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
    await udp.send({ data: utf8(JSON.stringify(info)).buffer as ArrayBuffer, address: this.multicast });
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
    if (!ipv4(host) || !validDevice(info) || info.fingerprint === this.identity().fingerprint) { return; }
    this.peers.set(info.fingerprint, { info, host, lastSeen: Date.now(), online: true });
    this.tick();
  }

  private async receive(message: socket.SocketMessageInfo): Promise<void> {
    const udp = this.udp;
    if (!udp || message.message.byteLength > 4096) { return; }
    const info = JSON.parse(text(new Uint8Array(message.message))) as DeviceInfo;
    const host = message.remoteInfo.address;
    if (!validDevice(info) || info.fingerprint === this.identity().fingerprint || !ipv4(host)) { return; }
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
    const identity = this.identity();
    const payload = JSON.stringify(identity);
    // 53317 first; Arcus moves to 53319… when another app (often LocalSend) holds it.
    const ports: number[] = [PORT, 53319, 53320, 53321];
    for (const port of ports) {
      const endpointInfo = this.identity();
      endpointInfo.port = port;
      const endpoint: Peer = { info: endpointInfo, host: host, lastSeen: Date.now(), online: true };
      try {
        const remote = JSON.parse(text(await HttpClient.post(endpoint, 'register', payload, 3000))) as DeviceInfo;
        if (!validDevice(remote) || remote.fingerprint === identity.fingerprint) { throw new HttpError(400); }
        this.remember(remote, host);
        return;
      } catch (e) {
        if (port === ports[ports.length - 1]) { throw e as Error; }
      }
    }
  }

  private async register(peer: Peer): Promise<void> {
    if (this.investigating.has(peer.host)) { return; }
    this.investigating.add(peer.host);
    try {
      const reply = JSON.parse(text(await HttpClient.post(peer, 'register', JSON.stringify(this.identity()), 3000))) as DeviceInfo;
      if (!validDevice(reply) || reply.fingerprint === this.identity().fingerprint ||
        (peer.info.fingerprint !== reply.fingerprint)) {
        throw new HttpError(400);
      }
    } finally {
      this.investigating.delete(peer.host);
    }
  }
}
