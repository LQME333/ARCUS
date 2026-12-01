import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { randomBytes, randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { DatabaseSync } from 'node:sqlite';

test('private installation: two issuers, concurrent redemption, sync, rename, expiry, deletion and leave', async () => {
  const dir = await mkdtemp(join(tmpdir(), 'arcus-test-'));
  const child = spawn(process.execPath,[new URL('./server.mjs',import.meta.url).pathname],{env:{...process.env,PORT:'0',ARCUS_DATA:dir},stdio:['ignore','pipe','inherit']});
  try {
    const [ready] = await once(child.stdout,'data');
    const base='http://127.0.0.1:'+ready.toString().match(/port: (\d+)/)[1];
    const api=async(path,body={},token='')=>{
      const r=await fetch(base+'/api/'+path,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(body)});
      return {status:r.status,...await r.json()};
    };
    const admin=(await readFile(join(dir,'native-key'),'utf8')).trim();
    const native=async name=>{
      const device={id:randomUUID(),secret:randomBytes(32).toString('hex'),name};
      assert.equal((await api('enroll',device,admin)).status,200);
      return device;
    };
    const mac=await native('Mac'), phone=await native('Huawei');
    const ticket=async device=>(await api('code',{},device.secret)).code;
    const c=await ticket(mac);
    const results=await Promise.all([api('pair',{code:c}),api('pair',{code:c})]);
    assert.deepEqual(results.map(r=>r.status).sort(),[200,400]);
    const web=results.find(r=>r.status===200);
    assert.match(results.find(r=>r.status===400).error,/已经使用/);
    const web2=await api('pair',{code:await ticket(phone)});
    assert.equal(web2.status,200);
    for(const device of [mac,phone]) assert.equal((await api('state',{},device.secret)).peers.find(p=>p.id===web.id).name,'Web');
    assert.equal((await api('rename',{name:'My browser'},web.secret)).status,200);
    assert.equal((await api('rename',{peer:mac.id,name:'Hijack'},web.secret)).status,403);
    assert.equal((await api('rename',{peer:web2.id,name:'Renamed by Mac'},mac.secret)).status,200);
    assert.equal((await api('state',{},web2.secret)).name,'Renamed by Mac');
    assert.equal((await api('rename',{peer:phone.id,name:'Not web'},mac.secret)).status,404);
    for(const device of [mac,phone]) {
      assert.equal((await api('state',{},device.secret)).peers.find(p=>p.id===web.id).name,'My browser');
      const message={id:randomUUID(),to:device.id,body:'hello'};
      for(let send=0;send<2;send++) assert.equal((await api('send',message,web.secret)).status,200);
      assert.equal((await api('state',{},device.secret)).messages.length,1);
      const data=randomBytes(270000).toString('base64');
      assert.equal((await api('send',{id:randomUUID(),to:web.id,body:'',file:'data.bin',data},device.secret)).status,200);
      const incoming=(await api('state',{},web.secret)).messages.at(-1);
      assert.equal((await api('file-json',{seq:incoming.seq},web.secret)).data,data);
      assert.equal((await api('file-json',{seq:incoming.seq},web2.secret)).status,404);
    }
    const upload=filename=>api('send',{id:randomUUID(),to:mac.id,body:'',file:filename,data:''},web.secret);
    assert.equal((await upload('图'.repeat(72)+'.png')).status,200);
    assert.equal((await upload('图'.repeat(73)+'.png')).status,400);
    const expired=await ticket(phone);
    const database=new DatabaseSync(join(dir,'devices.db'));
    database.prepare('UPDATE codes SET expires=? WHERE code=?').run(Date.now()-1,expired);
    database.close();
    assert.match((await api('pair',{code:expired})).error,/已过期/);
    for(let i=0;i<4;i++)assert.match((await api('pair',{code:'bad'})).error,/不正确/);
    assert.equal((await api('pair',{code:await ticket(mac)})).status,429);
    assert.equal((await api('remove',{peer:web.id},phone.secret)).status,200);
    assert.equal((await api('state',{},web.secret)).status,401);
    assert.ok(!(await api('state',{},mac.secret)).peers.some(p=>p.id===web.id));
    assert.ok(!(await api('state',{},mac.secret)).messages.some(m=>m.sender===web.id||m.recipient===web.id));
    assert.equal((await api('send',{id:randomUUID(),to:mac.id,body:'bye'},web2.secret)).status,200);
    assert.equal((await api('leave',{},mac.secret)).status,404);
    assert.equal((await api('leave',{},web2.secret)).status,200);
    assert.equal((await api('state',{},web2.secret)).status,401);
    assert.ok(!(await api('state',{},phone.secret)).peers.some(p=>p.id===web2.id));
    const leftovers=new DatabaseSync(join(dir,'devices.db'));
    assert.equal(leftovers.prepare('SELECT count(*) AS n FROM messages').get().n,0);
    assert.equal(leftovers.prepare('SELECT count(*) AS n FROM parts').get().n,0);
    assert.equal(leftovers.prepare("SELECT count(*) AS n FROM devices WHERE kind='web'").get().n,0);
    leftovers.close();
  } finally {
    child.kill(); await once(child,'exit'); await rm(dir,{recursive:true});
  }
});
