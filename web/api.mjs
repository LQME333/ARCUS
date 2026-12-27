import { createHash, randomBytes, randomInt, randomUUID, timingSafeEqual } from 'node:crypto';
import { Buffer } from 'node:buffer';

export const tables = ['CREATE TABLE IF NOT EXISTS devices(id TEXT PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL, secret TEXT UNIQUE NOT NULL, active INTEGER DEFAULT 1)', 'CREATE TABLE IF NOT EXISTS codes(code TEXT PRIMARY KEY, issuer TEXT, expires INTEGER, used INTEGER DEFAULT 0)', 'CREATE TABLE IF NOT EXISTS limits(ip TEXT PRIMARY KEY,count INTEGER,until INTEGER)', 'CREATE TABLE IF NOT EXISTS messages(seq INTEGER PRIMARY KEY,id TEXT,sender TEXT,recipient TEXT,body TEXT,date INTEGER,file TEXT,bytes BLOB,UNIQUE(sender,id))', 'CREATE TABLE IF NOT EXISTS parts(seq INTEGER, part INTEGER, data BLOB, PRIMARY KEY(seq,part))', 'CREATE INDEX IF NOT EXISTS inbound ON messages(recipient,seq)', 'CREATE INDEX IF NOT EXISTS outbound ON messages(sender,seq)'];
tables.push('CREATE TABLE IF NOT EXISTS registration(secret TEXT PRIMARY KEY, expires INTEGER NOT NULL)');
tables.push('CREATE TABLE IF NOT EXISTS enrolls(ip TEXT PRIMARY KEY,count INTEGER,until INTEGER)');
tables.push('CREATE TABLE IF NOT EXISTS newest(id INTEGER PRIMARY KEY, seq INTEGER NOT NULL)');

/**
 * Every device belongs to a group. Devices only see, message and manage devices of their own group, so each
 * person's devices and browsers are isolated from everyone else's. A native device that enrolls without a code
 * starts its own group; with an 8-digit code from another device it joins that device's group. Browsers join
 * the group of the device whose code they enter. Devices registered before groups existed (with the
 * installation key or a registration ticket) stay together in the "owner" group.
 */
export const OWNER = 'owner';
export function migrate(run) {
  for (const column of ['grp TEXT','type TEXT','seen INTEGER']) { try { run('ALTER TABLE devices ADD COLUMN '+column); } catch {} }
  run('UPDATE devices SET grp=? WHERE grp IS NULL',OWNER);
  run('CREATE INDEX IF NOT EXISTS members ON devices(grp)');
}

/** Free-tier safeguards: messages and attachments expire, and attachment storage is capped. */
export const RETENTION = 7*86400000;
export const DEVICE_QUOTA = 256*1048576;
export const TOTAL_QUOTA = 3*1073741824;
export const ENROLL_LIMIT = 20;

/**
 * What kind of device each one is, for its icon, and when it last talked to the service, for "online" and
 * "last seen". The time lives in memory and is written to the database at most every 30 minutes, because
 * writes are the scarcest part of the free service and devices ask every few seconds.
 */
export const TYPES = new Set(['phone','tablet','laptop','desktop']);
export const ONLINE = 75000;
/** A device not seen for 7 days (or never since tracking began) can be removed by any device of its group. */
export const STALE = 7*86400000;
/** Devices of the apps not seen for 30 days are removed automatically; they rejoin by pressing Start again. */
export const EXPIRE = 30*86400000;
const SEEN_WRITE = 1800000;
/**
 * A browser that shows a QR code instead of asking for the 8 digits: the code holds a random link, and a device that
 * scans it lets the browser in after its user agrees. Links live in memory only, so opening the page writes nothing;
 * after a restart of the service the page just asks for another one. LINK is how long one lasts, and how long the
 * user has to answer once it was scanned.
 */
export const LINK = 120000;
export const LINKS_PER_ADDRESS = 10, LINKS = 5000;
const hash=s=>createHash('sha256').update(s).digest('hex');
const fail=(status,message)=>{throw Object.assign(Error(message),{status})};
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;
/**
 * Rate limits count per IPv4 address, and per /64 network for IPv6: one home connection or phone usually holds a whole
 * /64, so counting single IPv6 addresses would let one person try codes from billions of addresses.
 */
export function bucket(ip){
  ip=String(ip??'').split('%')[0];
  const v4=/^(?:::ffff:)?(\d{1,3}(?:\.\d{1,3}){3})$/i.exec(ip);if(v4)return v4[1];
  if(!ip.includes(':'))return ip;
  const [head,tail]=ip.toLowerCase().split('::'),groups=s=>s?s.split(':').flatMap(g=>g.includes('.')?['0','0']:[g]):[];
  const left=groups(head),right=groups(tail),all=tail===undefined?left:[...left,...Array(Math.max(0,8-left.length-right.length)).fill('0'),...right];
  return all.slice(0,4).map(g=>(parseInt(g,16)||0).toString(16)).join(':')+'::/64';
}
function name(value){if(typeof value!=='string'||!value.trim()||value.trim().length>64)fail(400,'设备名称须为 1–64 个字符');return value.trim()}

export function dispatch(store, key, route, auth, address, b) {
    const {get, all, run, transaction} = store;
    const reply = (status, data) => Response.json(data, {status});
    const now = Date.now(), ip = bucket(address);
    // Message numbers only grow, also after the newest messages are deleted: every device asks for "messages after the
    // last number I have", so a number used twice would never reach it. The highest one is stored before deleting.
    // A service from before that did not store it, and a device may be ahead of what is left: start far beyond.
    if(store.newest===undefined){
      const kept=get('SELECT seq FROM newest WHERE id=1')?.seq,last=get('SELECT max(seq) AS n FROM messages').n??0;
      store.newest=kept===undefined?last+(get('SELECT 1 AS n FROM devices LIMIT 1')?1000000:0):Math.max(last,kept);
    }
    const keepNewest=()=>run('INSERT OR REPLACE INTO newest(id,seq) VALUES(1,?)',store.newest);
    // The addresses kept for rate limits are dropped within a minute of their window ending.
    if(!(store.pruned>now-60000)){
      store.pruned=now;
      run('DELETE FROM limits WHERE until<?',now);
      run('DELETE FROM enrolls WHERE until<?',now);
    }
    if(!(store.cleaned>now-600000)){
      store.cleaned=now;
      transaction(()=>{
        keepNewest();
        run('DELETE FROM parts WHERE seq IN (SELECT seq FROM messages WHERE date<?)',now-RETENTION);
        run('DELETE FROM messages WHERE date<?',now-RETENTION);
        run('DELETE FROM codes WHERE expires<?',now-86400000);
        const gone="SELECT id FROM devices WHERE kind='native' AND seen<?";
        run('DELETE FROM parts WHERE seq IN (SELECT seq FROM messages WHERE sender IN ('+gone+') OR recipient IN ('+gone+'))',now-EXPIRE,now-EXPIRE);
        run('DELETE FROM messages WHERE sender IN ('+gone+') OR recipient IN ('+gone+')',now-EXPIRE,now-EXPIRE);
        run("DELETE FROM devices WHERE kind='native' AND seen<?",now-EXPIRE);
      });
    }
    // Wrong pairing codes count against the address for 5 minutes, whether a browser or a device entered them.
    const guessed=()=>{const limit=get('SELECT * FROM limits WHERE ip=?',ip);if(limit?.until>now && limit.count>=5)fail(429,'尝试过多，请在 5 分钟后重试');return limit};
    const missed=limit=>run('INSERT OR REPLACE INTO limits VALUES(?,?,?)',ip,limit?.until>now?limit.count+1:1,limit?.until>now?limit.until:now+300000);
    const redeem=value=>{
      const limit=guessed();
      const code=typeof value==='string' && /^\d{8}$/.test(value) ? get('SELECT * FROM codes WHERE code=?',value):null;
      if(!code||code.used||code.expires<=now){missed(limit);fail(400,!code?'配对码不正确':code.used?'配对码已经使用':'配对码已过期')}
      const issuer=get('SELECT grp FROM devices WHERE id=? AND active=1',code.issuer);
      if(!issuer){missed(limit);fail(400,'配对码已过期')}
      return issuer.grp;
    };
    if(route==='/api/registration'){
      if(!key || !timingSafeEqual(Buffer.from(hash(auth)),Buffer.from(hash(key)))) fail(403,'无法签发注册凭据');
      const ticket = randomBytes(10).toString('hex');
      run('DELETE FROM registration WHERE expires<=?',now);
      run('INSERT INTO registration VALUES(?,?)',hash(ticket),now+300000);
      return reply(200,{ticket});
    }
    if(route==='/api/enroll'){
      if(!uuid.test(b.id)||!/^([a-f0-9]{64})$/i.test(b.secret))fail(400,'设备凭据无效');
      const admin=!!key && !!auth && timingSafeEqual(Buffer.from(hash(auth)),Buffer.from(hash(key)));
      const ticket=!admin && !!auth && !/^\d{8}$/.test(auth) && !!get('SELECT secret FROM registration WHERE secret=? AND expires>?',hash(auth),now);
      if(auth && !admin && !ticket && !/^\d{8}$/.test(auth))fail(403,'注册凭据错误或已过期');
      const old=get('SELECT * FROM devices WHERE id=?',b.id);
      if(old && (old.kind!=='native'||old.secret!==hash(b.secret)))fail(409,'设备身份冲突');
      const label=name(b.name);
      const type=TYPES.has(b.type)?b.type:(old?.type??null);
      let group=old?.grp;
      if(admin||ticket) group=OWNER;
      else if(auth) group=redeem(auth);
      else if(!old){
        const count=get('SELECT * FROM enrolls WHERE ip=?',ip);
        if(count?.until>now && count.count>=ENROLL_LIMIT)fail(429,'注册过于频繁，请稍后重试');
        run('INSERT OR REPLACE INTO enrolls VALUES(?,?,?)',ip,count?.until>now?count.count+1:1,count?.until>now?count.until:now+3600000);
        group=randomUUID();
      }
      transaction(()=>{
        // A device that joins another group brings along the browsers it paired, if it was their only device.
        if(old && old.grp!==group && !get("SELECT id FROM devices WHERE grp=? AND kind='native' AND id<>?",old.grp,old.id))
          run("UPDATE devices SET grp=? WHERE grp=? AND kind='web'",group,old.grp);
        run('INSERT INTO devices(id,name,kind,secret,grp,type,seen) VALUES(?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name,grp=excluded.grp,type=excluded.type,seen=excluded.seen',b.id,label,'native',hash(b.secret),group,type,now);
        if(auth && /^\d{8}$/.test(auth)) run('UPDATE codes SET used=1 WHERE code=?',auth);
        if(ticket) run('DELETE FROM registration WHERE secret=?',hash(auth));
        if(auth && /^\d{8}$/.test(auth)) run('DELETE FROM limits WHERE ip=?',ip);
      });
      return reply(200,{ok:true,joined:!!auth && !admin && !ticket});
    }
    if(route==='/api/pair'){
      const group=redeem(b.code);
      const secret=randomBytes(32).toString('hex'), id='web-'+randomUUID();
      // Browsers name themselves (for example "Chrome · macOS") so they can be told apart in the device lists.
      const label=typeof b.name==='string'&&b.name.trim()&&b.name.trim().length<=64?b.name.trim():'Web';
      transaction(()=>{run('UPDATE codes SET used=1 WHERE code=?',b.code);run('INSERT INTO devices(id,name,kind,secret,grp,seen) VALUES(?,?,?,?,?,?)',id,label,'web',hash(secret),group,now);run('DELETE FROM limits WHERE ip=?',ip);});
      return reply(200,{id,secret});
    }
    const links=store.links??=new Map(), live=id=>{const l=links.get(id);return l?.expires>now?l:null};
    if(route==='/api/link'){
      for(const [id,l] of links)if(l.expires<=now)links.delete(id);
      // Reloading the page over and over only drops the oldest links of the same address.
      const same=[...links].filter(([,l])=>l.ip===ip);
      if(same.length>=LINKS_PER_ADDRESS)links.delete(same[0][0]);
      else if(links.size>=LINKS)fail(503,'服务暂时不可用');
      const link=randomBytes(16).toString('base64url'), secret=randomBytes(32).toString('hex');
      const label=typeof b.name==='string'?b.name.replace(/[\p{C}\p{Z}]+/gu,' ').trim().slice(0,64):'';
      links.set(link,{ip,name:label||'Web',secret:hash(secret),expires:now+LINK,state:'waiting'});
      return reply(200,{link,secret,lasts:LINK});
    }
    if(route==='/api/link-state'){
      // The secret becomes the identity of the browser once a device lets it in, so an answer lost on the way is asked for again.
      const secret=hash(auth), paired=get("SELECT id FROM devices WHERE secret=? AND kind='web' AND active=1",secret);
      if(paired)return reply(200,{state:'connected',id:paired.id});
      const l=[...links.values()].find(l=>l.secret===secret);
      return reply(200,{state:l?.expires>now?l.state:'expired'});
    }
    if(route==='/api/scan'){
      // Needs no registration: knowing the link only gives the name to ask the user about.
      const l=live(String(b.link));if(!l||l.state==='refused'||l.state==='connected')fail(400,'二维码已失效');
      if(l.state==='waiting'){l.state='scanned';l.expires=now+LINK}
      return reply(200,{name:l.name});
    }
    const me=get('SELECT * FROM devices WHERE secret=? AND active=1',hash(auth));
    if(!me)fail(401,'此设备已解除配对');
    (store.seen??=new Map()).set(me.id,now);
    if(!(me.seen>now-SEEN_WRITE)) run('UPDATE devices SET seen=? WHERE id=?',now,me.id);
    const member=id=>get('SELECT * FROM devices WHERE id=? AND grp=? AND active=1',String(id),me.grp);
    const stale=p=>!(store.seen.get(p.id)>now-ONLINE) && !(Math.max(store.seen.get(p.id)??0,p.seen??0)>now-STALE);
    // Apps remove browsers at any time; any device removes another device of its group that has gone stale.
    const removable=p=>p.id!==me.id && ((me.kind==='native' && p.kind==='web') || stale(p));
    if(route==='/api/code' && me.kind==='native'){
      let code;do{code=String(randomInt(100000000)).padStart(8,'0')}while(get('SELECT code FROM codes WHERE code=?',code));
      run('UPDATE codes SET expires=? WHERE issuer=? AND used=0 AND expires>?',now,me.id,now);
      run('INSERT INTO codes(code,issuer,expires) VALUES(?,?,?)',code,me.id,now+300000);
      return reply(200,{code,expires:now+300000});
    }
    if(route==='/api/connect' && me.kind==='native'){
      const l=live(String(b.link));
      // Repeated by the device whose first answer was lost.
      if(l?.state==='connected' && l.by===me.id)return reply(200,{ok:true});
      if(!l||l.state==='refused'||l.state==='connected')fail(400,'二维码已失效');
      if(b.accept===true){
        run('INSERT INTO devices(id,name,kind,secret,grp,seen) VALUES(?,?,?,?,?,?)','web-'+randomUUID(),l.name,'web',l.secret,me.grp,now);
        l.state='connected';l.by=me.id;
      }else l.state='refused';
      return reply(200,{ok:true});
    }
    if(route==='/api/state'){
      const after=Number(b.after||0);if(!Number.isSafeInteger(after)||after<0)fail(400,'无效游标');
      // A device ahead of the service got its number before numbers were kept: go on from there. The step is limited,
      // so a wrong value cannot use the numbers up.
      if(after>store.newest && after-store.newest<=1000000){store.newest=after;keepNewest()}
      // Devices report their type with each poll; it is stored only when it changes.
      if(me.kind==='native' && TYPES.has(b.type) && b.type!==me.type) run('UPDATE devices SET type=? WHERE id=?',b.type,me.id);
      const peers=all('SELECT id,name,kind,type,seen FROM devices WHERE kind<>? AND grp=? AND active=1 ORDER BY name,id',me.kind,me.grp).map(p=>{
        const recent=store.seen.get(p.id);
        return {id:p.id,name:p.name,type:p.kind==='web'?'web':(p.type??null),seen:Math.max(recent??0,p.seen??0)||null,online:recent>now-ONLINE,removable:removable(p)};
      });
      const messages=all('SELECT seq,id,sender,recipient,body,date,file,coalesce(length(bytes),(SELECT sum(length(data)) FROM parts WHERE parts.seq=messages.seq),0) AS size FROM messages WHERE (sender=? OR recipient=?) AND seq>? ORDER BY seq LIMIT 100',me.id,me.id,after);
      return reply(200,{id:me.id,name:me.name,peers,messages});
    }
    if(route==='/api/rename'){
      const target=b.peer===undefined?me.id:String(b.peer);
      if(target!==me.id){
        if(me.kind!=='native')fail(403,'只能修改本设备名称');
        if(member(target)?.kind!=='web')fail(404,'设备已移除');
      }
      run('UPDATE devices SET name=? WHERE id=?',name(b.name),target);return reply(200,{ok:true});
    }
    // Removing a device deletes its identity and every message or attachment it sent or received.
    const forget=id=>{transaction(()=>{
      keepNewest();
      run('DELETE FROM parts WHERE seq IN (SELECT seq FROM messages WHERE sender=? OR recipient=?)',id,id);
      run('DELETE FROM messages WHERE sender=? OR recipient=?',id,id);
      run('DELETE FROM devices WHERE id=?',id);
    });store.seen.delete(id)};
    if(route==='/api/remove'){
      const target=member(b.peer);
      if(target){
        if(!removable(target))fail(403,me.kind==='native'?'只能移除网页设备，或 7 天以上没有上线的设备':'只能移除 7 天以上没有上线的设备');
        forget(target.id);
      }
      return reply(200,{ok:true});
    }
    if(route==='/api/leave' && me.kind==='web'){forget(me.id);return reply(200,{ok:true})}
    if(route==='/api/send'){
      if(!uuid.test(b.id)||typeof b.to!=='string'||typeof b.body!=='string')fail(400,'消息无效');
      if(Buffer.byteLength(b.body)>4096)fail(400,'消息太长（最多 4096 字节，约 1300 个汉字），请分成几条发送');
      const target=member(b.to);
      if(!target||target.kind===me.kind)fail(404,'设备已移除');
      // A repeated send whose first answer was lost: it is already stored, so it must not count against the limits again.
      if(get('SELECT seq FROM messages WHERE sender=? AND id=?',me.id,b.id))return reply(200,{ok:true});
      let bytes=null,file=null;
      if(b.file !== undefined){
        file=b.file;
        if(typeof file!=='string' || !file || file==='.' || file==='..' || /[\\/\p{Cc}]|(?![\u200c\u200d])\p{Cf}/u.test(file))
          fail(400,'文件名包含无效字符');
        if(Buffer.byteLength(file)>220) fail(400,'文件名过长，请缩短后重试（最多 220 个 UTF-8 字节）');
        if(typeof b.data!=='string') fail(400,'附件无效');
        bytes=Buffer.from(b.data,'base64');b.data=null;
        if(bytes.length>33554432) fail(413,'单文件上限为 32 MiB');
        const used=get('SELECT coalesce(sum(length(p.data)),0) AS n FROM parts p JOIN messages m ON m.seq=p.seq WHERE m.sender=?',me.id).n;
        if(used+bytes.length>DEVICE_QUOTA) fail(413,'这台设备 7 天内发送的附件已达 256 MiB 上限，请稍后再发');
        if(get('SELECT coalesce(sum(length(data)),0) AS n FROM parts').n+bytes.length>TOTAL_QUOTA) fail(507,'服务器存储空间已满，请稍后再试');
      }
      else if(!b.body.trim())fail(400,'请输入消息');
      transaction(() => {
        const seq=++store.newest;
        run('INSERT INTO messages(seq,id,sender,recipient,body,date,file) VALUES(?,?,?,?,?,?,?)', seq,b.id,me.id,b.to,b.body,now,file);
        if (!bytes) return;
        for (let offset=0; offset<bytes.length; offset+=262144)
          run('INSERT INTO parts(seq,part,data) VALUES(?,?,?)',seq,offset/262144,bytes.subarray(offset,offset+262144));
      });return reply(200,{ok:true});
    }
    if(route==='/api/file'||route==='/api/file-json'){
      const seq=Number(b.seq), m=get('SELECT file,bytes FROM messages WHERE seq=? AND (sender=? OR recipient=?)',seq,me.id,me.id);
      if (!m?.file) fail(404,'附件不存在或已过期（服务器只保留 7 天）');
      // The answer is written into one buffer of its final size, reading the 256 KiB parts one at a time, so a
      // 32 MiB attachment is not held several times over (parts, file, base64, JSON) within the 128 MB of a Worker.
      const view=data=>Buffer.from(data instanceof ArrayBuffer?data:data.buffer,data.byteOffset??0,data.byteLength);
      const {size,count}=m.bytes?{size:m.bytes.byteLength,count:1}:get('SELECT coalesce(sum(length(data)),0) AS size,count(*) AS count FROM parts WHERE seq=?',seq);
      const part=i=>view(m.bytes??get('SELECT data FROM parts WHERE seq=? AND part=?',seq,i).data);
      if(route==='/api/file'){
        const out=Buffer.allocUnsafe(size);let at=0;
        for(let i=0;i<count;i++){const p=part(i);out.set(p,at);at+=p.length}
        return new Response(out,{headers:{'Content-Type':'application/octet-stream'}});
      }
      const out=Buffer.allocUnsafe(11+4*Math.ceil(size/3));let at=out.write('{"data":"',0,'latin1'),carry=null;
      for(let i=0;i<count;i++){
        // Base64 works in groups of 3 bytes: the 1 or 2 bytes left over from a part go in front of the next one.
        const p=carry?Buffer.concat([carry,part(i)]):part(i), last=i===count-1, cut=last?p.length:p.length-p.length%3;
        at+=out.write(p.subarray(0,cut).toString('base64'),at,'latin1');
        carry=cut<p.length?Buffer.from(p.subarray(cut)):null;
      }
      out.write('"}',at,'latin1');
      return new Response(out,{headers:{'Content-Type':'application/json'}});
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
    // splice(0) lets the received chunks go as soon as they are joined: an attachment arrives as up to 45 MB of JSON.
    try{body=JSON.parse(Buffer.concat(chunks.splice(0)).toString())}catch{fail(400,'请求格式错误')}
    if(!body || typeof body!=='object' || Array.isArray(body)) fail(400,'请求格式错误');
    const auth=(request.headers.get('authorization')||'').replace(/^Bearer(\s+|$)/,'').trim();
    return dispatch(store,key,url.pathname,auth,ip,body);
  }catch(e){return Response.json({error:e.status?e.message:'服务暂时不可用'},{status:e.status||500})}
}
