import { LAN_ONLY } from './Edition';
import { http, connection } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { preferences } from '@kit.ArkData';
import { Peer } from '../model/Protocol';

interface WebPeer { id: string; name: string; online?: boolean; }
export interface WebMessage {
  seq: number; id: string; sender: string; recipient: string; body: string; date: number; file?: string;
}
interface WebSnapshot { peers: WebPeer[]; messages: WebMessage[]; }
export interface Ticket { code: string; expires: number; }

export interface WebRequest { id?:string; name?:string; type?:string; secret?:string; after?:number; seq?:number; to?:string; body?:string; file?:string; data?:string; peer?:string; }

export const WEB_SERVICE = 'https://arcus-transfer.arcus-lqme.workers.dev';
const EDGE_FALLBACK: string[] = ['104.21.48.1', '172.67.140.1', '104.21.1.1', '172.67.70.9'];
/** Longest time spent trying other Cloudflare addresses after the normal request failed. */
const EDGE_BUDGET: number = 25000;
/** The service no longer has this attachment (it keeps them for 7 days): asking again is of no use. */
export const WEB_FILE_LOST: string = 'web_err_expired';
interface WebReply { status: number; body: string; }

function neighbours(ip: string): string[] {
  const p = ip.split('.').map((x: string): number => Number(x));
  return [1, -1, 2].map((d: number): string => `${p[0]}.${p[1]}.${p[2]}.${(p[3] - 1 + d + 254) % 254 + 1}`);
}
/** Keys of the explanations in string.json (same wording as the other apps). */
function networkKey(code: number): string {
  if (code === 2300035 || code === 2300058 || code === 2300059 || code === 2300060 || code === 2300077) { return 'web_err_cert'; }
  if (code === 2300006) { return 'web_err_dns'; }
  if (code === 2300028) { return 'web_err_timeout'; }
  return 'web_err_offline';
}
function statusKey(status: number, route: string): string {
  if (route === 'file-json' && (status === 404 || status === 410)) { return WEB_FILE_LOST; }
  switch (status) {
    case 401: return 'web_err_unpaired';
    case 400: return route === 'enroll' ? 'web_err_code' : 'web_err_server';
    case 403: return route === 'enroll' ? 'web_err_code' : 'web_err_rejected';
    case 404: return 'web_err_gone';
    case 409: return 'web_err_conflict';
    case 413: return 'web_err_file_limit';
    case 429: return 'web_err_too_many';
    case 507: return 'web_err_full';
    default: return 'web_err_server';
  }
}

export class WebConnection {
  peers: Peer[] = [];
  base: string;
  private secret: string;
  cursor: number;
  private prefs: preferences.Preferences;
  constructor(prefs: preferences.Preferences) {
    this.prefs=prefs;
    this.base = prefs.getSync('webBase',WEB_SERVICE) as string;
    this.secret = prefs.getSync('webSecret','') as string;
    this.cursor = prefs.getSync('webCursor',0) as number;
  }
  /** Never true in the LAN-only AppGallery edition, so nothing is synced or sent to the web service. */
  get enrolled(): boolean { return !LAN_ONLY && this.secret.length > 0; }
  async request(route: string, body: WebRequest, key: string = this.secret, base: string = this.base): Promise<string> {
    // The AppGallery edition never contacts the web service, whatever calls this.
    if (LAN_ONLY) { throw new Error('web_err_offline'); }
    if (!/^https:\/\/[a-zA-Z0-9.-]+(:[0-9]+)?$/.test(base) && !/^http:\/\/(localhost|127\.0\.0\.1):[0-9]+$/.test(base)) {
      throw new Error('web_err_offline');
    }
    let reply: WebReply;
    const started = Date.now();
    try {
      reply = await this.post(base, route, body, key);
    } catch (e) {
      const code = (e as BusinessError).code;
      // 2300006: name not resolved; the other network failures may be an intercepted Cloudflare address.
      // 2300028 on an attachment after a while: the line was slow, not intercepted; sending it all again elsewhere
      // only doubles the wait. (Within 30 s it is a connection that never started.)
      const slow = code === 2300028 && (route === 'send' || route === 'file-json') && Date.now() - started > 30000;
      if (code === 2300006 || slow || !base.startsWith('https://')) { throw new Error(networkKey(code)); }
      const other = await this.viaOtherEdge(base, route, body, key);
      if (!other) { throw new Error(networkKey(code)); }
      reply = other;
    }
    // The service forgot this device (unused for 30 days, for example): without this it could never pair again.
    if (reply.status === 401 && key !== '' && key === this.secret) { this.unpaired(); }
    if (reply.status !== 200) { throw new Error(statusKey(reply.status, route)); }
    return reply.body;
  }
  private async post(base: string, route: string, body: WebRequest, key: string,
    connectTimeout: number = 10000): Promise<WebReply> {
    const client = http.createHttp();
    try {
      const result = await client.request(base+'/api/'+route, { method: http.RequestMethod.POST,
        header: { 'Content-Type':'application/json', 'Authorization':'Bearer '+key },
        extraData: JSON.stringify(body), expectDataType: http.HttpDataType.STRING,
        maxLimit:route==='file-json'?46*1024*1024:5*1024*1024, connectTimeout:connectTimeout,
        // readTimeout limits the whole exchange here (not idle time): attachments of up to 32 MiB get 5 minutes.
        readTimeout:route==='send'||route==='file-json'?300000:60000 });
      return { status: result.responseCode as number, body: result.result as string };
    } finally { client.destroy(); }
  }
  /**
   * Some home broadband in China hijacks the exact Cloudflare addresses DNS returns for workers.dev and answers
   * with a forged certificate. Other addresses in Cloudflare's ranges serve the same hostname, so the app points
   * the hostname at a neighbouring or fixed address (a DNS rule for this app only) and tries again. TLS still
   * checks the certificate against the hostname, so an intercepted connection is never accepted.
   * Where the service is blocked outright, every address fails: stop after EDGE_BUDGET so the user is not kept
   * waiting for minutes, and give each address a shorter connection timeout than the first attempt.
   */
  private async viaOtherEdge(base: string, route: string, body: WebRequest, key: string): Promise<WebReply | undefined> {
    const deadline = Date.now() + EDGE_BUDGET;
    const host = base.replace(/^https:\/\//, '').replace(/:.*$/, '');
    const tried = new Set<string>();
    const candidates: string[] = [];
    try { await connection.removeCustomDnsRule(host); } catch (_) {}
    try {
      for (const address of await connection.getAddressesByName(host)) {
        const ip = address.address;
        if (!/^\d+\.\d+\.\d+\.\d+$/.test(ip)) { continue; }
        tried.add(ip);
        candidates.push(...neighbours(ip));
      }
    } catch (_) {}
    candidates.push(...EDGE_FALLBACK);
    for (const ip of candidates) {
      if (Date.now() >= deadline) { break; }
      if (tried.has(ip)) { continue; }
      tried.add(ip);
      try {
        await connection.addCustomDnsRule(host, [ip]);
        const reply = await this.post(base, route, body, key, 5000);
        if (reply.body.startsWith('error code: 10')) { await connection.removeCustomDnsRule(host); continue; }
        return reply;
      } catch (_) {
        try { await connection.removeCustomDnsRule(host); } catch (_) {}
      }
    }
    return undefined;
  }
  private unpaired(): void {
    this.secret = '';
    this.cursor = 0;
    this.peers = [];
    this.prefs.deleteSync('webSecret');
    this.prefs.putSync('webCursor', 0);
    this.prefs.flush().catch((): void => {});
  }
  /**
   * Registers this phone. Without a code it starts its own group; with the 8-digit code shown by another of the
   * user's devices it joins that device's group and shares its web devices. The secret is kept until the service
   * confirms it, so a retry after a lost answer reuses it (a new one would be refused as another device's).
   */
  async enroll(base: string, code: string, id: string, alias: string, type: string): Promise<void> {
    let secret = this.prefs.getSync('webRegistrationSecret','') as string;
    if (secret === '') {
      secret = (util.generateRandomUUID()+util.generateRandomUUID()).replace(/-/g,'');
      this.prefs.putSync('webRegistrationSecret',secret);await this.prefs.flush();
    }
    await this.request('enroll',{ id:id, name:alias, type:type, secret:secret },code.replace(/\s/g,''),base);
    this.base=base;this.secret=secret;
    this.prefs.putSync('webBase',base);this.prefs.putSync('webSecret',secret);this.prefs.deleteSync('webRegistrationSecret');await this.prefs.flush();
  }
  async issue(): Promise<Ticket> { this.active(); return JSON.parse(await this.request('code',{})) as Ticket; }
  /**
   * Every request counts against the free service limits: ask every 3 s only for 2 minutes after web activity
   * (pairing, sending, receiving), every 30 s while web devices are paired, and every 10 minutes when there are none.
   */
  private activeUntil: number = 0;
  active(): void { this.activeUntil = Date.now() + 120000; }
  /** Failed requests in a row: retried after 5, 10, 20… up to 60 s instead of waiting the full interval. */
  failures: number = 0;
  syncDelay(): number {
    if (Date.now() < this.activeUntil) { return 3000; }
    const normal = this.peers.length > 0 ? 30000 : 600000;
    return this.failures > 0 ? Math.min(normal, 60000, 5000 * Math.pow(2, Math.min(this.failures - 1, 4))) : normal;
  }
  async sync(type: string): Promise<WebMessage[]> {
    const state=JSON.parse(await this.request('state',{after:this.cursor,type:type})) as WebSnapshot;
    this.failures=0;
    this.peers=state.peers.map((p: WebPeer): Peer => ({
      info:{fingerprint:p.id,alias:p.name,deviceType:'web',version:'2.0',protocol:'http',port:0,download:false,arcusChat:true},
      host:'',online:true,away:p.online !== true,lastSeen:Date.now()
    }));
    return state.messages;
  }
  async accepted(seq: number): Promise<void> {
    this.prefs.putSync('webCursor',seq);await this.prefs.flush();this.cursor=seq;
  }
}
