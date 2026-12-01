import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { preferences } from '@kit.ArkData';
import { Peer } from '../model/Protocol';

interface WebPeer { id: string; name: string; }
export interface WebMessage {
  seq: number; id: string; sender: string; recipient: string; body: string; date: number; file?: string;
}
interface WebSnapshot { peers: WebPeer[]; messages: WebMessage[]; }
export interface Ticket { code: string; expires: number; }

export interface WebRequest { id?:string; name?:string; secret?:string; after?:number; seq?:number; to?:string; body?:string; file?:string; data?:string; peer?:string; }

export class WebConnection {
  peers: Peer[] = [];
  base: string;
  private secret: string;
  cursor: number;
  private prefs: preferences.Preferences;
  constructor(prefs: preferences.Preferences) {
    this.prefs=prefs;
    this.base = prefs.getSync('webBase','https://arcus-transfer.arcus-lqme.workers.dev') as string;
    this.secret = prefs.getSync('webSecret','') as string;
    this.cursor = prefs.getSync('webCursor',0) as number;
  }
  get enrolled(): boolean { return this.secret.length > 0; }
  async request(route: string, body: WebRequest, key: string = this.secret, base: string = this.base): Promise<string> {
    if (!/^https:\/\/[a-zA-Z0-9.-]+(:[0-9]+)?$/.test(base) && !/^http:\/\/(localhost|127\.0\.0\.1):[0-9]+$/.test(base)) {
      throw new Error('请输入 HTTPS 服务地址，或本机回环地址');
    }
    const client = http.createHttp();
    try {
      const result = await client.request(base+'/api/'+route, { method: http.RequestMethod.POST,
        header: { 'Content-Type':'application/json', 'Authorization':'Bearer '+key },
        extraData: JSON.stringify(body), expectDataType: http.HttpDataType.STRING,
        maxLimit:route==='file-json'?46*1024*1024:5*1024*1024, readTimeout:60000, connectTimeout:10000 });
      const value = result.result as string;
      if (result.responseCode !== 200) { throw new Error((JSON.parse(value) as Record<string,string>).error); }
      return value;
    } finally { client.destroy(); }
  }
  async enroll(base: string, admin: string, id: string, alias: string): Promise<void> {
    const secret = (util.generateRandomUUID()+util.generateRandomUUID()).replace(/-/g,'');
    await this.request('enroll',{ id:id, name:alias, secret:secret },admin,base);
    this.base=base;this.secret=secret;
    this.prefs.putSync('webBase',base);this.prefs.putSync('webSecret',secret);await this.prefs.flush();
  }
  async issue(): Promise<Ticket> { return JSON.parse(await this.request('code',{})) as Ticket; }
  async sync(): Promise<WebMessage[]> {
    const state=JSON.parse(await this.request('state',{after:this.cursor})) as WebSnapshot;
    this.peers=state.peers.map((p: WebPeer): Peer => ({
      info:{fingerprint:p.id,alias:p.name,deviceType:'web',version:'2.0',protocol:'http',port:0,download:false,arcusChat:true},
      host:'',online:true,lastSeen:Date.now()
    }));
    return state.messages;
  }
  async accepted(seq: number): Promise<void> {
    this.prefs.putSync('webCursor',seq);await this.prefs.flush();this.cursor=seq;
  }
}
