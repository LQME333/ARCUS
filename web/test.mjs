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

test('public groups: enroll without credential, isolation, joining with a code, browsers follow, quotas', async () => {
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
    const device=name=>({id:randomUUID(),secret:randomBytes(32).toString('hex'),name});
    const code=async d=>(await api('code',{},d.secret)).code;
    const ids=async d=>(await api('state',{},d.secret)).peers.map(p=>p.id).sort();

    // The owner's devices registered with the installation key keep working together.
    const ownerMac=device('Owner Mac');
    assert.equal((await api('enroll',ownerMac,admin)).status,200);
    const ownerWeb=await api('pair',{code:await code(ownerMac)});

    // Anyone can enroll without a credential; each starts an isolated group.
    const alice=device('Alice phone'), bob=device('Bob phone');
    assert.equal((await api('enroll',alice)).status,200);
    assert.equal((await api('enroll',bob)).status,200);
    assert.equal((await api('enroll',device('x'),'not-a-ticket')).status,403);
    const aliceWeb=await api('pair',{code:await code(alice)});
    const bobWeb=await api('pair',{code:await code(bob)});
    assert.deepEqual(await ids(alice),[aliceWeb.id]);
    assert.deepEqual(await ids(bob),[bobWeb.id]);
    assert.deepEqual(await ids(ownerMac),[ownerWeb.id]);
    assert.deepEqual((await api('state',{},aliceWeb.secret)).peers.map(p=>p.id),[alice.id]);

    // No reaching across groups: send, rename, remove and download all fail.
    assert.equal((await api('send',{id:randomUUID(),to:bob.id,body:'hi'},aliceWeb.secret)).status,404);
    assert.equal((await api('send',{id:randomUUID(),to:bobWeb.id,body:'hi'},alice.secret)).status,404);
    assert.equal((await api('rename',{peer:bobWeb.id,name:'x'},alice.secret)).status,404);
    assert.equal((await api('remove',{peer:bobWeb.id},alice.secret)).status,200);
    assert.equal((await api('state',{},bobWeb.secret)).status,200);
    assert.equal((await api('send',{id:randomUUID(),to:bob.id,body:'mine'},bobWeb.secret)).status,200);
    const bobSeq=(await api('state',{},bob.secret)).messages.at(-1).seq;
    assert.equal((await api('file-json',{seq:bobSeq},alice.secret)).status,404);

    // Re-enrolling (rename) keeps the group; a wrong code counts as a failed attempt.
    assert.equal((await api('enroll',{...alice,name:'Alice renamed'})).status,200);
    assert.deepEqual(await ids(alice),[aliceWeb.id]);
    assert.equal((await api('enroll',device('guess'),'12345678')).status,400);

    // Alice's laptop joins her group with a code from her phone and sees her browser.
    const laptop=device('Alice laptop');
    const joined=await api('enroll',laptop,await code(alice));
    assert.equal(joined.status,200); assert.equal(joined.joined,true);
    assert.deepEqual(await ids(laptop),[aliceWeb.id]);
    assert.deepEqual((await api('state',{},aliceWeb.secret)).peers.map(p=>p.id).sort(),[alice.id,laptop.id].sort());

    // Bob's phone joins Alice's group: its browser comes along because Bob had no other device.
    assert.equal((await api('enroll',bob,await code(alice))).status,200);
    assert.deepEqual(await ids(alice),[aliceWeb.id,bobWeb.id].sort());
    assert.ok((await api('state',{},bobWeb.secret)).peers.some(p=>p.id===laptop.id));

    // Owner group stays separate from everyone.
    assert.deepEqual(await ids(ownerMac),[ownerWeb.id]);

    // Attachment quota per device and expiry of old messages.
    const big=randomBytes(30*1048576).toString('base64');
    const database=new DatabaseSync(join(dir,'devices.db'));
    for(let i=0;i<8;i++) assert.equal((await api('send',{id:randomUUID(),to:alice.id,body:'',file:'b'+i+'.bin',data:big},aliceWeb.secret)).status,200);
    const over=await api('send',{id:randomUUID(),to:alice.id,body:'',file:'over.bin',data:big},aliceWeb.secret);
    assert.equal(over.status,413); assert.match(over.error,/256 MiB/);
    database.prepare('UPDATE messages SET date=?').run(Date.now()-8*86400000);
    database.close();
    // Cleanup runs at most every 10 minutes per server; a fresh server process runs it on its first request.
    child.kill(); await once(child,'exit');
    const again = spawn(process.execPath,[new URL('./server.mjs',import.meta.url).pathname],{env:{...process.env,PORT:'0',ARCUS_DATA:dir},stdio:['ignore','pipe','inherit']});
    try {
      const [up] = await once(again.stdout,'data');
      const base2='http://127.0.0.1:'+up.toString().match(/port: (\d+)/)[1];
      const r=await fetch(base2+'/api/state',{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+alice.secret},body:'{}'});
      assert.equal(r.status,200);
      const left=new DatabaseSync(join(dir,'devices.db'));
      assert.equal(left.prepare('SELECT count(*) AS n FROM parts').get().n,0);
      assert.equal(left.prepare('SELECT count(*) AS n FROM messages').get().n,0);
      left.close();
    } finally { again.kill(); await once(again,'exit'); }
  } finally {
    if(child.exitCode===null && child.signalCode===null){child.kill(); await once(child,'exit');}
    await rm(dir,{recursive:true});
  }
});

test('device type and online status: reported on enroll or poll, written rarely, visible to the group', async () => {
  const dir = await mkdtemp(join(tmpdir(), 'arcus-test-'));
  const child = spawn(process.execPath,[new URL('./server.mjs',import.meta.url).pathname],{env:{...process.env,PORT:'0',ARCUS_DATA:dir},stdio:['ignore','pipe','inherit']});
  try {
    const [ready] = await once(child.stdout,'data');
    const base='http://127.0.0.1:'+ready.toString().match(/port: (\d+)/)[1];
    const api=async(path,body={},token='')=>{
      const r=await fetch(base+'/api/'+path,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(body)});
      return {status:r.status,...await r.json()};
    };
    const phone={id:randomUUID(),secret:randomBytes(32).toString('hex'),name:'Phone',type:'phone'};
    const laptop={id:randomUUID(),secret:randomBytes(32).toString('hex'),name:'Laptop'};
    assert.equal((await api('enroll',phone)).status,200);
    assert.equal((await api('enroll',laptop,(await api('code',{},phone.secret)).code)).status,200);
    const web=await api('pair',{code:(await api('code',{},phone.secret)).code});
    let peers=(await api('state',{},web.secret)).peers;
    const find=id=>peers.find(p=>p.id===id);
    assert.equal(find(phone.id).type,'phone');
    assert.equal(find(laptop.id).type,null);
    assert.equal(find(phone.id).online,true);
    // An already enrolled device reports its type with a poll; unknown types are ignored.
    await api('state',{type:'laptop'},laptop.secret);
    await api('state',{type:'toaster'},phone.secret);
    peers=(await api('state',{},web.secret)).peers;
    assert.equal(find(laptop.id).type,'laptop');
    assert.equal(find(phone.id).type,'phone');
    assert.ok(find(laptop.id).seen>Date.now()-60000);
    const mine=(await api('state',{},phone.secret)).peers;
    assert.deepEqual(mine.map(p=>[p.type,p.online]),[['web',true]]);
    // After a restart, devices that have not asked since show their stored last-seen time but are not online.
    child.kill(); await once(child,'exit');
    const again = spawn(process.execPath,[new URL('./server.mjs',import.meta.url).pathname],{env:{...process.env,PORT:'0',ARCUS_DATA:dir},stdio:['ignore','pipe','inherit']});
    try {
      const [up] = await once(again.stdout,'data');
      const r=await fetch('http://127.0.0.1:'+up.toString().match(/port: (\d+)/)[1]+'/api/state',{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+web.secret},body:'{}'});
      const after=(await r.json()).peers.find(p=>p.id===laptop.id);
      assert.equal(after.online,false); assert.ok(after.seen>0);
    } finally { again.kill(); await once(again,'exit'); }
  } finally {
    if(child.exitCode===null && child.signalCode===null){child.kill(); await once(child,'exit');}
    await rm(dir,{recursive:true});
  }
});

test('removing stale devices, automatic expiry after 30 days and browser names', async () => {
  const dir = await mkdtemp(join(tmpdir(), 'arcus-test-'));
  const start=async()=>{const c=spawn(process.execPath,[new URL('./server.mjs',import.meta.url).pathname],{env:{...process.env,PORT:'0',ARCUS_DATA:dir},stdio:['ignore','pipe','inherit']});const [r]=await once(c.stdout,'data');return {c,base:'http://127.0.0.1:'+r.toString().match(/port: (\d+)/)[1]}};
  let {c:child,base}=await start();
  try {
    const api=async(path,body={},token='')=>{
      const r=await fetch(base+'/api/'+path,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(body)});
      return {status:r.status,...await r.json()};
    };
    const device=(name,type)=>({id:randomUUID(),secret:randomBytes(32).toString('hex'),name,type});
    const phone=device('Phone','phone'), oldPhone=device('Phone','phone'), laptop=device('Laptop','laptop');
    assert.equal((await api('enroll',phone)).status,200);
    for(const d of [oldPhone,laptop]) assert.equal((await api('enroll',d,(await api('code',{},phone.secret)).code)).status,200);
    const web=await api('pair',{code:(await api('code',{},phone.secret)).code,name:'Chrome · macOS'});
    const web2=await api('pair',{code:(await api('code',{},phone.secret)).code,name:'x'.repeat(80)});
    let peers=(await api('state',{},phone.secret)).peers;
    assert.deepEqual(peers.map(p=>p.name).sort(),['Chrome · macOS','Web']);
    // The old identity has not been seen for 8 days: anyone in the group may remove it; active devices are protected.
    const database=new DatabaseSync(join(dir,'devices.db'));
    database.prepare('UPDATE devices SET seen=? WHERE id=?').run(Date.now()-8*86400000,oldPhone.id);
    peers=(await api('state',{},web.secret)).peers;
    assert.equal(peers.find(p=>p.id===oldPhone.id).removable,true);
    assert.equal(peers.find(p=>p.id===laptop.id).removable,false);
    assert.equal((await api('remove',{peer:laptop.id},web.secret)).status,403);
    assert.equal((await api('remove',{peer:phone.id},laptop.secret)).status,403);
    assert.equal((await api('remove',{peer:web2.id},web.secret)).status,403);
    assert.equal((await api('remove',{peer:web2.id},laptop.secret)).status,200);
    assert.equal((await api('remove',{peer:oldPhone.id},web.secret)).status,200);
    assert.equal((await api('state',{},oldPhone.secret)).status,401);
    assert.deepEqual((await api('state',{},web.secret)).peers.map(p=>p.id).sort(),[phone.id,laptop.id].sort());
    // A device not seen for 31 days is removed automatically with its messages; it can enroll again.
    await api('send',{id:randomUUID(),to:laptop.id,body:'to laptop'},web.secret);
    database.prepare('UPDATE devices SET seen=? WHERE id=?').run(Date.now()-31*86400000,laptop.id);
    database.close();
    child.kill(); await once(child,'exit');
    ({c:child,base}=await start());
    assert.equal((await api('state',{},phone.secret)).status,200);
    const left=new DatabaseSync(join(dir,'devices.db'));
    assert.equal(left.prepare('SELECT count(*) AS n FROM devices WHERE id=?').get(laptop.id).n,0);
    assert.equal(left.prepare('SELECT count(*) AS n FROM messages WHERE recipient=?').get(laptop.id).n,0);
    left.close();
    assert.equal((await api('enroll',laptop,(await api('code',{},phone.secret)).code)).status,200);
    assert.ok((await api('state',{},web.secret)).peers.some(p=>p.id===laptop.id));
  } finally {
    if(child.exitCode===null && child.signalCode===null){child.kill(); await once(child,'exit');}
    await rm(dir,{recursive:true});
  }
});

test('attachments of every size come back byte for byte, as JSON and as binary', async () => {
  const dir = await mkdtemp(join(tmpdir(), 'arcus-test-'));
  const child = spawn(process.execPath,[new URL('./server.mjs',import.meta.url).pathname],{env:{...process.env,PORT:'0',ARCUS_DATA:dir},stdio:['ignore','pipe','inherit']});
  try {
    const [ready] = await once(child.stdout,'data');
    const base='http://127.0.0.1:'+ready.toString().match(/port: (\d+)/)[1];
    const post=(path,body,token)=>fetch(base+'/api/'+path,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(body)});
    const mac={id:randomUUID(),secret:randomBytes(32).toString('hex'),name:'Mac'};
    assert.equal((await post('enroll',mac,'')).status,200);
    const web=await (await post('pair',{code:(await (await post('code',{},mac.secret)).json()).code},'')).json();
    // Parts are 256 KiB, and base64 works in groups of 3 bytes: sizes around both boundaries.
    for(const size of [0,1,2,3,262143,262144,262145,262146,524288,524289,786433]){
      const data=randomBytes(size);
      assert.equal((await post('send',{id:randomUUID(),to:web.id,body:'',file:size+'.bin',data:data.toString('base64')},mac.secret)).status,200);
      const {messages}=await (await post('state',{},web.secret)).json();
      const seq=messages.at(-1).seq;assert.equal(messages.at(-1).size,size);
      const json=await post('file-json',{seq},web.secret);
      assert.equal(json.status,200);assert.match(json.headers.get('content-type'),/^application\/json/);
      assert.ok(Buffer.from((await json.json()).data,'base64').equals(data),'file-json '+size);
      const raw=await post('file',{seq},web.secret);
      assert.equal(raw.status,200);assert.ok(Buffer.from(await raw.arrayBuffer()).equals(data),'file '+size);
    }
    assert.equal((await post('file-json',{seq:'x'},web.secret)).status,404);
  } finally {
    child.kill(); await once(child,'exit'); await rm(dir,{recursive:true});
  }
});

test('wrong codes count per IPv4 address and per IPv6 /64 network', async () => {
  const { bucket, api, tables, migrate } = await import('./api.mjs');
  assert.equal(bucket('203.0.113.7'),'203.0.113.7');
  assert.equal(bucket('::ffff:203.0.113.7'),'203.0.113.7');
  assert.equal(bucket('2001:db8:aa:bb:1:2:3:4'),'2001:db8:aa:bb::/64');
  assert.equal(bucket('2001:0DB8:00aa:00bb::9'),'2001:db8:aa:bb::/64');
  assert.equal(bucket('2001:db8::1'),'2001:db8:0:0::/64');
  assert.equal(bucket('fe80::1%en0'),'fe80:0:0:0::/64');
  assert.equal(bucket('::1'),'0:0:0:0::/64');
  assert.equal(bucket('local'),'local');
  const db=new DatabaseSync(':memory:');
  for(const t of tables)db.exec(t);
  const store={get:(s,...a)=>db.prepare(s).get(...a),all:(s,...a)=>db.prepare(s).all(...a),run:(s,...a)=>db.prepare(s).run(...a),
    transaction(fn){db.exec('BEGIN');try{fn();db.exec('COMMIT')}catch(e){db.exec('ROLLBACK');throw e}}};
  migrate(store.run);
  const pair=async ip=>(await api(new Request('http://x/api/pair',{method:'POST',headers:{'content-type':'application/json'},body:'{"code":"00000000"}'}),store,'',ip)).status;
  for(let i=1;i<=5;i++)assert.equal(await pair('2001:db8:1:2::'+i),400);
  assert.equal(await pair('2001:db8:1:2:ffff::9'),429);
  assert.equal(await pair('2001:db8:1:3::1'),400);
  assert.equal(await pair('198.51.100.1'),400);
  db.close();
});

test('message numbers never repeat, so nothing sent after a removal or the 7-day cleanup is missed', async () => {
  const { api, tables, migrate, DEVICE_QUOTA } = await import('./api.mjs');
  const db=new DatabaseSync(':memory:');
  for(const t of tables)db.exec(t);
  const open=()=>({get:(s,...a)=>db.prepare(s).get(...a),all:(s,...a)=>db.prepare(s).all(...a),run:(s,...a)=>db.prepare(s).run(...a),
    transaction(fn){db.exec('BEGIN');try{fn();db.exec('COMMIT')}catch(e){db.exec('ROLLBACK');throw e}}});
  let store=open();migrate(store.run);
  const call=async(path,body={},token='')=>{
    const r=await api(new Request('http://x/api/'+path,{method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+token},body:JSON.stringify(body)}),store,'','198.51.100.1');
    return {status:r.status,...await r.json()};
  };
  const mac={id:randomUUID(),secret:randomBytes(32).toString('hex'),name:'Mac'};
  assert.equal((await call('enroll',mac)).status,200);
  const pair=async()=>call('pair',{code:(await call('code',{},mac.secret)).code});
  const say=async(web,body)=>assert.equal((await call('send',{id:randomUUID(),to:mac.id,body},web.secret)).status,200);
  let cursor=0;
  const news=async()=>{const {messages}=await call('state',{after:cursor},mac.secret);if(messages.length)cursor=messages.at(-1).seq;return messages.map(m=>m.body)};
  const first=await pair();
  for(const text of ['1','2','3'])await say(first,text);
  assert.deepEqual(await news(),['1','2','3']);
  // The browser with the newest messages is removed and another one is paired.
  await call('remove',{peer:first.id},mac.secret);
  const second=await pair();await say(second,'after removal');
  assert.deepEqual(await news(),['after removal']);
  // A quiet week: every message expires while the service restarts.
  db.prepare('UPDATE messages SET date=?').run(Date.now()-8*86400000);store=open();
  assert.deepEqual(await news(),[]);assert.equal(db.prepare('SELECT count(*) AS n FROM messages').get().n,0);
  store=open();await say(second,'after a quiet week');
  assert.deepEqual(await news(),['after a quiet week']);
  // A device that is already ahead (numbers were not kept before) gets the next message; absurd values change nothing.
  cursor+=500;assert.deepEqual(await news(),[]);
  await call('state',{after:Number.MAX_SAFE_INTEGER},second.secret);
  await say(second,'after the gap');assert.deepEqual(await news(),['after the gap']);assert.ok(cursor<1000);
  // The first start after the version that did not store the number: its newest messages were deleted, and something
  // is sent before the device that is ahead asks.
  for(const text of ['x','y'])await say(second,text);
  assert.deepEqual(await news(),['x','y']);
  db.exec('DELETE FROM messages');db.exec('DELETE FROM newest');store=open();
  await say(second,'first after the update');assert.deepEqual(await news(),['first after the update']);
  store=open();await say(second,'and the next');assert.deepEqual(await news(),['and the next']);
  // Repeating a send that already arrived succeeds even when the device has no quota left for another copy.
  const file={id:randomUUID(),to:mac.id,body:'',file:'a.bin',data:randomBytes(1000).toString('base64')};
  assert.equal((await call('send',file,second.secret)).status,200);
  const {seq}=db.prepare("SELECT seq FROM messages WHERE file='a.bin'").get();
  db.prepare('INSERT INTO parts VALUES(?,1,zeroblob(?))').run(seq,DEVICE_QUOTA-1000);
  assert.equal((await call('send',{...file,id:randomUUID()},second.secret)).status,413);
  assert.equal((await call('send',file,second.secret)).status,200);
  assert.equal(db.prepare("SELECT count(*) AS n FROM messages WHERE file='a.bin'").get().n,1);
  // A message that is too long says so.
  assert.match((await call('send',{id:randomUUID(),to:mac.id,body:'长'.repeat(1366)},second.secret)).error,/太长/);
  assert.equal((await call('send',{id:randomUUID(),to:mac.id,body:'长'.repeat(1365)},second.secret)).status,200);
  db.close();
});

test('QR code of the page: a browser shows a link, a device scans it and lets it in, once and only after agreeing', async () => {
  const {api,tables,migrate,LINK,LINKS,LINKS_PER_ADDRESS}=await import('./api.mjs');
  const db=new DatabaseSync(':memory:');for(const s of tables)db.exec(s);
  const open=()=>{const store={get:(q,...a)=>db.prepare(q).get(...a),all:(q,...a)=>db.prepare(q).all(...a),run:(q,...a)=>db.prepare(q).run(...a),
    transaction(fn){db.exec('BEGIN');try{fn();db.exec('COMMIT')}catch(e){db.exec('ROLLBACK');throw e}}};migrate(store.run);return store};
  let store=open();
  const call=async(route,body={},token='',ip='198.51.100.7')=>{const r=await api(new Request('http://arcus/api/'+route,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(body)}),store,'',ip);return {status:r.status,...await r.json()}};
  const device=async name=>{const d={id:randomUUID(),secret:randomBytes(32).toString('hex'),name};assert.equal((await call('enroll',d)).status,200);return d};
  const phone=await device('Phone'), stranger=await device('Stranger');
  const state=async l=>(await call('link-state',{},l.secret)).state;
  const webs=()=>db.prepare("SELECT count(*) AS n FROM devices WHERE kind='web'").get().n;

  const l=await call('link',{name:' Chrome\n\nPress Connect\u202e · Windows '});
  assert.equal(l.status,200);assert.match(l.link,/^[\w-]{22}$/);assert.match(l.secret,/^[a-f0-9]{64}$/);assert.equal(l.lasts,LINK);
  assert.equal(await state(l),'waiting');assert.equal((await call('state',{},l.secret)).status,401);
  // The link does not reveal the secret, nor the secret the link; neither one lets anybody in by itself.
  assert.equal(await state({secret:l.link}),'expired');assert.equal((await call('scan',{link:l.secret})).status,400);
  // Scanning needs no registration, gives the name on one line, and shows on the page.
  assert.deepEqual(await call('scan',{link:l.link}),{status:200,name:'Chrome Press Connect · Windows'});
  assert.equal(await state(l),'scanned');assert.equal(webs(),0);
  // Only a registered device answers, and only an explicit yes counts.
  assert.equal((await call('connect',{link:l.link,accept:true})).status,401);assert.equal(await state(l),'scanned');
  assert.equal((await call('connect',{link:l.link,accept:true},phone.secret)).status,200);
  assert.equal((await call('connect',{link:l.link,accept:true},phone.secret)).status,200); // its first answer was lost
  assert.equal((await call('connect',{link:l.link,accept:true},stranger.secret)).status,400);
  assert.equal((await call('scan',{link:l.link})).status,400);assert.equal(webs(),1);
  const done=await call('link-state',{},l.secret);assert.equal(done.state,'connected');
  const mine=await call('state',{},l.secret);assert.equal(mine.id,done.id);assert.deepEqual(mine.peers.map(p=>p.id),[phone.id]);
  assert.deepEqual((await call('state',{},phone.secret)).peers.map(p=>p.name),['Chrome Press Connect · Windows']);
  assert.deepEqual((await call('state',{},stranger.secret)).peers,[]);
  // The page finds out even if the service restarted in between. A browser cannot let another one in.
  store=open();assert.equal((await call('link-state',{},l.secret)).id,done.id);
  const second=await call('link');assert.equal((await call('connect',{link:second.link,accept:true},l.secret)).status,404);
  // Declined, also when the answer is not a clear yes: it cannot be accepted afterwards.
  assert.equal((await call('connect',{link:second.link,accept:'yes'},phone.secret)).status,200);
  assert.equal(await state(second),'refused');assert.equal((await call('connect',{link:second.link,accept:true},phone.secret)).status,400);
  // It expires; scanning gives the user the full time to answer, but only once.
  const real=Date.now;let shift=0;Date.now=()=>real()+shift;
  try{
    const old=await call('link');shift+=LINK+1000;assert.equal(await state(old),'expired');
    assert.equal((await call('scan',{link:old.link})).status,400);assert.equal((await call('connect',{link:old.link,accept:true},phone.secret)).status,400);
    const slow=await call('link');shift+=LINK-5000;assert.equal((await call('scan',{link:slow.link})).name,'Web');
    shift+=LINK-5000;assert.equal((await call('scan',{link:slow.link})).status,200);assert.equal(await state(slow),'scanned');
    shift+=10000;assert.equal(await state(slow),'expired');assert.equal(webs(),1);
    // Removed on another device: the old link does not bring the browser back.
    assert.equal((await call('remove',{peer:done.id},phone.secret)).status,200);assert.equal(await state(l),'expired');
    // One address holds a few links at a time and the service a limited number, without writing any of them down.
    const many=[];for(let i=0;i<LINKS_PER_ADDRESS+1;i++)many.push(await call('link'));
    assert.equal(await state(many[0]),'expired');assert.equal(await state(many[1]),'waiting');assert.equal(await state(many.at(-1)),'waiting');
    for(let i=store.links.size;i<LINKS;i++)store.links.set('x'+i,{ip:'other',expires:Date.now()+LINK});
    assert.equal((await call('link',{},'','203.0.113.9')).status,503);assert.equal((await call('link')).status,200);
    shift+=LINK+1000;assert.equal((await call('link',{},'','203.0.113.9')).status,200);assert.equal(store.links.size,1);
  }finally{Date.now=real}
  db.close();
});
