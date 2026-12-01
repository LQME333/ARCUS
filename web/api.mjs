import { createHash, randomBytes, randomInt, randomUUID, timingSafeEqual } from 'node:crypto';
import { Buffer } from 'node:buffer';

export const tables = ['CREATE TABLE IF NOT EXISTS devices(id TEXT PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL, secret TEXT UNIQUE NOT NULL, active INTEGER DEFAULT 1)', 'CREATE TABLE IF NOT EXISTS codes(code TEXT PRIMARY KEY, issuer TEXT, expires INTEGER, used INTEGER DEFAULT 0)', 'CREATE TABLE IF NOT EXISTS limits(ip TEXT PRIMARY KEY,count INTEGER,until INTEGER)', 'CREATE TABLE IF NOT EXISTS messages(seq INTEGER PRIMARY KEY,id TEXT,sender TEXT,recipient TEXT,body TEXT,date INTEGER,file TEXT,bytes BLOB,UNIQUE(sender,id))', 'CREATE TABLE IF NOT EXISTS parts(seq INTEGER, part INTEGER, data BLOB, PRIMARY KEY(seq,part))', 'CREATE INDEX IF NOT EXISTS inbound ON messages(recipient,seq)', 'CREATE INDEX IF NOT EXISTS outbound ON messages(sender,seq)'];
tables.push('CREATE TABLE IF NOT EXISTS registration(secret TEXT PRIMARY KEY, expires INTEGER NOT NULL)');
const hash=s=>createHash('sha256').update(s).digest('hex');
const fail=(status,message)=>{throw Object.assign(Error(message),{status})};
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;
function name(value){if(typeof value!=='string'||!value.trim()||value.trim().length>64)fail(400,'设备名称须为 1–64 个字符');return value.trim()}

export function dispatch(store, key, route, auth, ip, b) {
    const {get, all, run, transaction} = store;
    const reply = (status, data) => Response.json(data, {status});
    const now = Date.now();
    if(route==='/api/registration'){
      if(!key || !timingSafeEqual(Buffer.from(hash(auth)),Buffer.from(hash(key)))) fail(403,'无法签发注册凭据');
      const ticket = randomBytes(10).toString('hex');
      run('DELETE FROM registration WHERE expires<=?',now);
      run('INSERT INTO registration VALUES(?,?)',hash(ticket),now+300000);
      return reply(200,{ticket});
    }
    if(route==='/api/enroll'){
      const admin=key && timingSafeEqual(Buffer.from(hash(auth)),Buffer.from(hash(key)));
      if(!admin && !get('SELECT secret FROM registration WHERE secret=? AND expires>?',hash(auth),now))
        fail(403,'注册凭据错误或已过期');
      if(!uuid.test(b.id)||!/^([a-f0-9]{64})$/i.test(b.secret))fail(400,'设备凭据无效');
      const old=get('SELECT * FROM devices WHERE id=?',b.id);
      if(old && (old.kind!=='native'||old.secret!==hash(b.secret)))fail(409,'设备身份冲突');
      transaction(()=>{
        run('INSERT INTO devices(id,name,kind,secret) VALUES(?,?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name',b.id,name(b.name),'native',hash(b.secret));
        if(!admin) run('DELETE FROM registration WHERE secret=?',hash(auth));
      });
      return reply(200,{ok:true});
    }
    if(route==='/api/pair'){
      const limit=get('SELECT * FROM limits WHERE ip=?',ip);
      if(limit?.until>now && limit.count>=5)fail(429,'尝试过多，请在 5 分钟后重试');
      const code=typeof b.code==='string' && /^\d{8}$/.test(b.code) ? get('SELECT * FROM codes WHERE code=?',b.code):null;
      if(!code||code.used||code.expires<=now){
        run('INSERT OR REPLACE INTO limits VALUES(?,?,?)',ip,limit?.until>now?limit.count+1:1,limit?.until>now?limit.until:now+300000);
        fail(400,!code?'配对码不正确':code.used?'配对码已经使用':'配对码已过期');
      }
      const secret=randomBytes(32).toString('hex'), id='web-'+randomUUID();
      transaction(()=>{run('UPDATE codes SET used=1 WHERE code=?',b.code);run('INSERT INTO devices(id,name,kind,secret) VALUES(?,?,?,?)',id,'Web','web',hash(secret));run('DELETE FROM limits WHERE ip=?',ip);});
      return reply(200,{id,secret});
    }
    const me=get('SELECT * FROM devices WHERE secret=? AND active=1',hash(auth));
    if(!me)fail(401,'此设备已解除配对');
    if(route==='/api/code' && me.kind==='native'){
      run('DELETE FROM codes WHERE expires<?',now-86400000);
      run('DELETE FROM limits WHERE until<?',now);
      let code;do{code=String(randomInt(100000000)).padStart(8,'0')}while(get('SELECT code FROM codes WHERE code=?',code));
      run('UPDATE codes SET expires=? WHERE issuer=? AND used=0 AND expires>?',now,me.id,now);
      run('INSERT INTO codes(code,issuer,expires) VALUES(?,?,?)',code,me.id,now+300000);
      return reply(200,{code,expires:now+300000});
    }
    if(route==='/api/state'){
      const after=Number(b.after||0);if(!Number.isSafeInteger(after)||after<0)fail(400,'无效游标');
      const peers=all('SELECT id,name FROM devices WHERE kind<>? AND active=1 ORDER BY name,id',me.kind);
      const messages=all('SELECT seq,id,sender,recipient,body,date,file,coalesce(length(bytes),(SELECT sum(length(data)) FROM parts WHERE parts.seq=messages.seq),0) AS size FROM messages WHERE (sender=? OR recipient=?) AND seq>? ORDER BY seq LIMIT 100',me.id,me.id,after);
      return reply(200,{id:me.id,name:me.name,peers,messages});
    }
    if(route==='/api/rename'){
      const target=b.peer===undefined?me.id:String(b.peer);
      if(target!==me.id){
        if(me.kind!=='native')fail(403,'只能修改本设备名称');
        if(!get("SELECT id FROM devices WHERE id=? AND kind='web' AND active=1",target))fail(404,'设备已移除');
      }
      run('UPDATE devices SET name=? WHERE id=?',name(b.name),target);return reply(200,{ok:true});
    }
    // Deleting a web device removes its identity and every message or attachment it sent or received.
    const forget=id=>transaction(()=>{
      run('DELETE FROM parts WHERE seq IN (SELECT seq FROM messages WHERE sender=? OR recipient=?)',id,id);
      run('DELETE FROM messages WHERE sender=? OR recipient=?',id,id);
      run("DELETE FROM devices WHERE id=? AND kind='web'",id);
    });
    if(route==='/api/remove' && me.kind==='native'){
      const peer=String(b.peer);
      if(get("SELECT id FROM devices WHERE id=? AND kind='web'",peer))forget(peer);
      return reply(200,{ok:true});
    }
    if(route==='/api/leave' && me.kind==='web'){forget(me.id);return reply(200,{ok:true})}
    if(route==='/api/send'){
      if(!uuid.test(b.id)||typeof b.to!=='string'||typeof b.body!=='string'||Buffer.byteLength(b.body)>4096)fail(400,'消息无效');
      if(!get('SELECT id FROM devices WHERE id=? AND active=1 AND kind<>?',b.to,me.kind))fail(404,'设备已移除');
      let bytes=null,file=null;
      if(b.file !== undefined){
        file=b.file;
        if(typeof file!=='string' || !file || file==='.' || file==='..' || /[\\/\p{Cc}\p{Cf}]/u.test(file))
          fail(400,'文件名包含无效字符');
        if(Buffer.byteLength(file)>220) fail(400,'文件名过长，请缩短后重试（最多 220 个 UTF-8 字节）');
        if(typeof b.data!=='string') fail(400,'附件无效');
        bytes=Buffer.from(b.data,'base64');
        if(bytes.length>33554432) fail(413,'单文件上限为 32 MiB');
      }
      else if(!b.body.trim())fail(400,'请输入消息');
      transaction(() => {
        if (get('SELECT seq FROM messages WHERE sender=? AND id=?',me.id,b.id)) return;
        run('INSERT INTO messages(id,sender,recipient,body,date,file) VALUES(?,?,?,?,?,?)', b.id,me.id,b.to,b.body,now,file);
        if (!bytes) return;
        const {seq} = get('SELECT seq FROM messages WHERE sender=? AND id=?',me.id,b.id);
        for (let offset=0; offset<bytes.length; offset+=262144)
          run('INSERT INTO parts(seq,part,data) VALUES(?,?,?)',seq,offset/262144,bytes.subarray(offset,offset+262144));
      });return reply(200,{ok:true});
    }
    if(route==='/api/file'||route==='/api/file-json'){
      const m=get('SELECT file,bytes FROM messages WHERE seq=? AND (sender=? OR recipient=?)',Number(b.seq),me.id,me.id);
      if (!m?.file) fail(404,'附件不存在');
      const bytes = m.bytes ? Buffer.from(m.bytes) : Buffer.concat(all('SELECT data FROM parts WHERE seq=? ORDER BY part',Number(b.seq)).map(p=>Buffer.from(p.data)));
      return route==='/api/file-json' ? reply(200,{data:bytes.toString('base64')}) : new Response(bytes,{headers:{'Content-Type':'application/octet-stream'}});
    }
    fail(404,'不存在');
}

export async function api(request, store, key, ip) {
  try {
    const url = new URL(request.url);
    if(request.method!=='POST') fail(405,'需要 POST 请求');
    if(!/^application\/json\b/i.test(request.headers.get('content-type')||'')) fail(415,'需要 JSON');
    const origin=request.headers.get('origin');
    if(origin && origin!==url.origin) fail(403,'来源不符');
    const limit=url.pathname==='/api/send'?45*1024*1024:8192;
    if(Number(request.headers.get('content-length'))>limit) fail(413,'内容过大');
    const chunks=[]; let size=0;
    for await(const part of request.body || []) {
      size+=part.length;
      if(size>limit) fail(413,'内容过大');
      chunks.push(part);
    }
    let body;
    try{body=JSON.parse(Buffer.concat(chunks).toString())}catch{fail(400,'请求格式错误')}
    if(!body || typeof body!=='object' || Array.isArray(body)) fail(400,'请求格式错误');
    const auth=(request.headers.get('authorization')||'').replace(/^Bearer /,'');
    return dispatch(store,key,url.pathname,auth,ip,body);
  }catch(e){return Response.json({error:e.status?e.message:'服务暂时不可用'},{status:e.status||500})}
}
