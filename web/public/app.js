'use strict';
// Arcus Web: pair this browser with one of your devices, then exchange messages and files with every device in
// your group. History is kept in this browser (IndexedDB); the service keeps messages and attachments for 7 days.
const $=s=>document.querySelector(s);
// Network trouble gets a plain message instead of a browser error such as "Failed to fetch", and never an endless wait.
const unavailable=status=>t('unavailable',status?(language==='zh'?`（${status}）`:` (${status})`):'');
/** A readable name for this browser, such as "Chrome · macOS", so it can be told apart in the device lists. */
function browserName(){
  const ua=navigator.userAgent;
  const browser=/HuaweiBrowser/.test(ua)?(language==='zh'?'华为浏览器':'Huawei Browser'):/MicroMessenger/.test(ua)?(language==='zh'?'微信':'WeChat'):/QQBrowser/.test(ua)?(language==='zh'?'QQ 浏览器':'QQ Browser'):/UCBrowser/.test(ua)?(language==='zh'?'UC 浏览器':'UC Browser'):
    /Edg\//.test(ua)?'Edge':/OPR\//.test(ua)?'Opera':/Firefox\//.test(ua)?'Firefox':/Chrome\//.test(ua)?'Chrome':/Safari\//.test(ua)?'Safari':t('browser');
  const system=/HarmonyOS|OpenHarmony/.test(ua)?'HarmonyOS':/Android/.test(ua)?'Android':/iPhone/.test(ua)?'iPhone':/iPad/.test(ua)||(/Macintosh/.test(ua)&&navigator.maxTouchPoints>1)?'iPad':
    /Windows/.test(ua)?'Windows':/Mac OS X|Macintosh/.test(ua)?'macOS':/Linux/.test(ua)?'Linux':'';
  return system?browser+' · '+system:browser;
}
let session=JSON.parse(localStorage.getItem('arcus.session')||'null'), peer='', peers=[], cursor=0, pendingSync=null, cache=[];
const database=new Promise((resolve,reject)=>{
  const req=indexedDB.open('arcus-chat',1);
  req.onupgradeneeded=()=>req.result.createObjectStore('records',{keyPath:['owner','seq']});
  req.onsuccess=()=>resolve(req.result);req.onerror=()=>reject(req.error);
});
async function records(batch){
  const owner=session?.id;if(!owner)return [];const db=await database;
  return new Promise((resolve,reject)=>{
    const tx=db.transaction('records',batch?'readwrite':'readonly'),store=tx.objectStore('records');let result;
    if(batch){for(const m of batch)store.put({...m,owner})}
    else{const q=store.getAll(IDBKeyRange.bound([owner,0],[owner,Number.MAX_SAFE_INTEGER]));q.onsuccess=()=>{result=q.result}}
    tx.oncomplete=()=>resolve(result);tx.onerror=tx.onabort=()=>reject(tx.error);
  });
}
function display(){const connected=!!session;$('header').classList.toggle('connected',connected);$('#pair').hidden=connected;$('#settings').hidden=!connected;$('#me').hidden=!connected;$('#workspace').hidden=!connected||!$('#prefs').hidden}
function error(e){$('#notice').textContent=e.message}
// form.requestSubmit() needs Safari 16 / iOS 16; older phones get the same submit event dispatched by hand.
const submit=form=>form.requestSubmit?form.requestSubmit():form.dispatchEvent(new Event('submit',{cancelable:true}));
// crypto.randomUUID() needs Chrome 92 / Safari 15.4 (some phone and in-app browsers are older).
const uuid=()=>crypto.randomUUID?crypto.randomUUID():'10000000-1000-4000-8000-100000000000'.replace(/[018]/g,c=>(c^crypto.getRandomValues(new Uint8Array(1))[0]&15>>c/4).toString(16));
// Every request gives up after 20 s without an answer. Attachments then have as long as they need to arrive, unless
// nothing at all arrives for a minute.
async function api(path,body={},progress,secret=session?.secret){
  const control=new AbortController();let timer=setTimeout(()=>control.abort(),20000);
  try{
    const response=await fetch('/api/'+path,{method:'POST',headers:{'Content-Type':'application/json',...(secret?{Authorization:'Bearer '+secret}:{})},body:JSON.stringify(body),signal:control.signal});
    if(response.status===401){await reset();throw Error(t('unpaired'))}
    if(!response.ok){let message;try{message=(await response.json()).error}catch{}throw Object.assign(Error(message?answer(message):unavailable(response.status)),{network:!message||response.status>=500,status:response.status})}
    if(path==='file'){
      const reader=response.body.getReader(),parts=[];let received=0;
      for(;;){
        clearTimeout(timer);timer=setTimeout(()=>control.abort(),60000);
        const {done,value}=await reader.read();if(done)break;
        parts.push(value);received+=value.length;progress?.(received);
      }
      return new Blob(parts,{type:'application/octet-stream'});
    }
    return await response.json();
  }catch(e){
    if(control.signal.aborted)throw Object.assign(Error(t('slow')),{network:true});
    if(e instanceof TypeError)throw Object.assign(Error(t('offline')),{network:true});
    if(e instanceof SyntaxError)throw Object.assign(Error(unavailable()),{network:true});
    throw e;
  }finally{clearTimeout(timer)}
}
// Forget this browser's identity and its cached conversations, e.g. after removal from another device.
async function reset(){
  const owner=session?.id;
  // Another tab may have paired this browser again meanwhile: that identity stays, and this tab goes on with it.
  const stored=JSON.parse(localStorage.getItem('arcus.session')||'null'), replaced=!!owner&&!!stored&&stored.id!==owner;
  if(!replaced)for(const key of ['arcus.session','arcus.peers','arcus.read'])localStorage.removeItem(key);
  session=null;read={};peer='';peers=[];cursor=0;cache=[];
  for(const {url} of thumbs.values())URL.revokeObjectURL(url);thumbs.clear();thumbBytes=0;
  $('#prefs').hidden=true;$('#messages').replaceChildren();$('nav').replaceChildren();$('#me').textContent='';
  $('#workspace').classList.remove('opened');display();newLink();
  if(!owner)return;
  try{
    const db=await database;
    await new Promise((resolve,reject)=>{
      const tx=db.transaction('records','readwrite');
      tx.objectStore('records').delete(IDBKeyRange.bound([owner,0],[owner,Number.MAX_SAFE_INTEGER]));
      tx.oncomplete=resolve;tx.onerror=tx.onabort=()=>reject(tx.error);
    });
  }catch{}
  if(replaced)location.reload();
}
// Paired in another tab: use that identity here too instead of asking for a second code.
addEventListener('storage',e=>{if(e.key==='arcus.session'&&e.newValue&&!session)location.reload()});

// ---- Presentation helpers --------------------------------------------------------------------------------
const ICONS={
  phone:'<rect x="7" y="2.5" width="10" height="19" rx="2.5"/><path d="M11 18.5h2"/>',
  tablet:'<rect x="4" y="3" width="16" height="18" rx="2.5"/><path d="M11 18h2"/>',
  laptop:'<rect x="5" y="5" width="14" height="10" rx="1.5"/><path d="M2.5 19h19"/>',
  desktop:'<rect x="3" y="4" width="18" height="12" rx="1.8"/><path d="M9 20h6M12 16v4"/>',
  web:'<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c3 3.5 3 14.5 0 18M12 3c-3 3.5-3 14.5 0 18"/>',
  file:'<path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z"/><path d="M14 3v5h5"/>',
  device:'<rect x="3" y="5" width="12" height="10" rx="1.5"/><rect x="15" y="8" width="6" height="12" rx="1.5"/>'
};
function icon(name){
  const s=document.createElementNS('http://www.w3.org/2000/svg','svg');
  s.setAttribute('viewBox','0 0 24 24');s.setAttribute('aria-hidden','true');s.innerHTML=ICONS[name]||ICONS.device;return s;
}
function element(tag,className,text){const e=document.createElement(tag);if(className)e.className=className;if(text!==undefined)e.textContent=text;return e}
function ago(ms){
  const minutes=Math.round((Date.now()-ms)/60000);
  if(minutes<1)return t('just_now');if(minutes<60)return t('minutes',minutes);
  const hours=Math.round(minutes/60);if(hours<24)return t('hours',hours);
  const days=Math.round(hours/24);return days<30?t('days',days):t('long_ago');
}
const status=p=>p.online?t('online'):p.seen?ago(p.seen):'';
const locale=()=>language==='zh'?'zh-CN':language;
const timeText=date=>new Intl.DateTimeFormat(locale(),{hour:'2-digit',minute:'2-digit',hourCycle:'h23'}).format(date);
function dayText(date){
  const today=new Date();today.setHours(0,0,0,0);
  const day=new Date(date);day.setHours(0,0,0,0);
  const diff=Math.round((today-day)/86400000);
  if(diff===0)return t('today');if(diff===1)return t('yesterday');
  return new Intl.DateTimeFormat(locale(),{month:'long',day:'numeric',...(day.getFullYear()===today.getFullYear()?{}:{year:'numeric'})}).format(day);
}
function size(bytes){
  if(!bytes)return '';if(bytes<1024)return bytes+' B';
  if(bytes<1048576)return (bytes/1024).toFixed(bytes<10240?1:0)+' KB';
  return (bytes/1048576).toFixed(bytes<10485760?1:0)+' MB';
}
const sorted=()=>[...peers].sort((a,b)=>(b.online-a.online)||a.name.localeCompare(b.name,locale())||a.id.localeCompare(b.id));

// Unread: the newest incoming message each conversation has shown, remembered per browser identity.
let read=JSON.parse(localStorage.getItem('arcus.read')||'{}');
const unread=id=>cache.some(m=>m.sender===id&&m.seq>(read[id]||0));
function markRead(id,items){
  const last=Math.max(0,...items.filter(m=>m.sender===id).map(m=>m.seq));
  if(last<=(read[id]||0))return false;
  read[id]=last;localStorage.setItem('arcus.read',JSON.stringify(read));return true;
}

// On phones the conversation is only on screen after a device is opened; the settings hide it everywhere.
const chatShown=()=>$('#chat').offsetParent!==null;
function devices(){
  const nav=$('nav');nav.replaceChildren();
  $('#noDevices').hidden=peers.length>0;
  for(const p of sorted()){
    const b=element('button');b.type='button';
    const badge=element('span','device-icon'+(p.online?' on':''));badge.append(icon(p.type));
    const text=element('span','device-text');text.append(element('span','device-name',p.name),element('span','device-status',status(p)));
    b.append(badge,text);
    if((p.id!==peer||!chatShown())&&unread(p.id)){const dot=element('span','unread');dot.title=t('new_messages');b.append(dot)}
    b.setAttribute('aria-current',String(p.id===peer));
    b.onclick=()=>{if(peer!==p.id)$('#messages').replaceChildren();peer=p.id;$('#workspace').classList.add('opened');devices();draw(true).catch(error)};
    nav.append(b);
  }
}
function head(){
  const target=peers.find(x=>x.id===peer);
  $('#title').textContent=target?.name||t('choose');
  $('#status').textContent=target?status(target):'';
  const badge=$('#chatIcon');badge.replaceChildren();badge.className='device-icon'+(target?.online?' on':'');
  if(target)badge.append(icon(target.type));
  $('#compose').hidden=!target;
  $('#remove').hidden=!target?.removable;
}

// Image attachments show as thumbnails, fetched once per page and kept as object URLs: up to 192 MB of them, after
// which the least recently shown pictures that are not on screen are let go (they are fetched again when needed).
const IMAGE=/\.(png|jpe?g|gif|webp|avif|bmp)$/i, thumbs=new Map(), loading=new Map(), THUMB_BUDGET=192*1048576;
let thumbBytes=0;
function trimThumbs(){
  if(thumbBytes<=THUMB_BUDGET)return;
  const visible=new Set([...document.querySelectorAll('#messages img')].map(img=>img.src));
  for(const [seq,{url,size}] of thumbs){
    if(thumbBytes<=THUMB_BUDGET)break;
    if(visible.has(url))continue;
    URL.revokeObjectURL(url);thumbs.delete(seq);thumbBytes-=size;
  }
}
// WeChat, QQ and similar in-app browsers ignore downloads without saying anything.
const IN_APP=/MicroMessenger|\bQQ\/|Weibo|DingTalk|Lark|AlipayClient/i.test(navigator.userAgent);
const saving=new Set();
async function download(m){
  if(saving.has(m.seq))return;
  saving.add(m.seq);let note='';
  const progress=n=>{if($('#notice').textContent===note||!note)$('#notice').textContent=note=t('downloading',m.file)+(n&&m.size?` ${Math.min(100,Math.round(n/m.size*100))}%`:'')};
  try{
    let url=thumbs.get(m.seq)?.url;
    if(!url){progress(0);url=URL.createObjectURL(await api('file',{seq:m.seq},progress))}
    const a=document.createElement('a');a.href=url;a.download=m.file;a.click();
    // Some mobile browsers read the file a while after the click.
    if(!thumbs.has(m.seq))setTimeout(()=>URL.revokeObjectURL(url),60000);
    if(IN_APP)$('#notice').textContent=t('in_app');
    else if($('#notice').textContent===note)$('#notice').textContent='';
  }catch(e){error(e)}finally{saving.delete(m.seq)}
}
function fileCard(m,note){
  const b=element('button','file');b.type='button';
  const text=element('span');text.append(element('b',null,m.file),element('small',null,note||[size(m.size),t('download')].filter(Boolean).join(' · ')));
  b.append(icon('file'),text);b.onclick=()=>download(m);return b;
}
function attachment(m){
  if(!IMAGE.test(m.file)||(m.size||0)>8388608)return fileCard(m);
  const b=element('button','thumb');b.type='button';b.title=m.file;b.setAttribute('aria-label',t('download_file',m.file));
  const img=document.createElement('img');img.alt=m.file;b.append(img);b.onclick=()=>download(m);
  // A thumbnail that finishes loading near the bottom keeps the conversation scrolled to the end.
  img.onload=()=>{const list=$('#messages');if(list.scrollHeight-list.scrollTop-list.clientHeight<img.clientHeight+120)list.scrollTop=list.scrollHeight};
  picture(img,m,()=>{if(b.isConnected)b.replaceWith(fileCard(m,t('expired_file')))});
  return b;
}
function picture(img,m,expired){
  const kept=thumbs.get(m.seq);
  if(kept){thumbs.delete(m.seq);thumbs.set(m.seq,kept);img.src=kept.url;return}
  if(!loading.has(m.seq))loading.set(m.seq,api('file',{seq:m.seq}).then(blob=>{
    const url=URL.createObjectURL(blob);thumbs.set(m.seq,{url,size:blob.size});thumbBytes+=blob.size;return url;
  }).finally(()=>loading.delete(m.seq)));
  // Only a 404 means the attachment is gone; a network failure leaves the picture to be tried again later.
  loading.get(m.seq).then(url=>{img.src=url}).catch(e=>{if(e.status===404)expired?.()});
}
// Several files sent together (6 or more in a row, each within a minute): one card with four squares and the
// count; a click lists them all. The same rule as the Mac, Windows, Android and HarmonyOS apps.
const GROUP_MIN=6, opened=new Set();
function tile(m,more){
  const t=element('span','tile');
  if(IMAGE.test(m.file)&&(m.size||0)<=8388608){const img=document.createElement('img');img.alt='';t.append(img);picture(img,m)}
  else t.append(element('b',null,((/\.([^.]+)$/.exec(m.file)||[])[1]||'?').slice(0,4).toUpperCase()));
  if(more>0)t.append(element('i','more','+'+more));
  return t;
}
function groupCard(files){
  const key=files[0].seq, card=element('div','group'+(opened.has(key)?' open':''));
  const head=element('button','group-head');head.type='button';
  const tiles=element('span','tiles');files.slice(0,4).forEach((m,i)=>tiles.append(tile(m,i===3?files.length-4:0)));
  const line=element('span','line');line.append(element('b',null,t('files',files.length)+' · '+size(files.reduce((n,m)=>n+(m.size||0),0))),element('i','chevron'));
  head.append(tiles,line);
  const rows=element('div','rows'),list=element('div','list');rows.append(list);
  const fill=()=>{if(list.childElementCount)return;for(const m of files){
    const row=element('button','row');row.type='button';row.title=m.file;
    const text=element('span');text.append(element('b',null,m.file),element('small',null,size(m.size)));
    row.append(tile(m,0),text);row.onclick=()=>download(m);list.append(row);
  }};
  if(opened.has(key))fill();
  head.onclick=()=>{if(opened.has(key))opened.delete(key);else{opened.add(key);fill()}card.classList.toggle('open',opened.has(key))};
  card.append(head,rows);return card;
}

async function draw(jump){
  if(!session)return;
  head();
  const items=cache;
  const list=$('#messages'), nodes=[];let day='';
  const conversation=items.filter(x=>x.sender===peer||x.recipient===peer);
  for(let i=0;i<conversation.length;i++){
    const m=conversation[i];
    let end=i;
    if(m.file)while(end+1<conversation.length&&conversation[end+1].file&&conversation[end+1].sender===m.sender&&
      (conversation[end+1].date||0)-(conversation[end].date||0)<=60000)end++;
    const batch=end-i+1>=GROUP_MIN?conversation.slice(i,end+1):null;
    const date=new Date(m.date||Date.now()), key=date.toDateString();
    if(key!==day){day=key;nodes.push(element('li','day',dayText(date)))}
    const li=element('li',m.sender===session.id?'out':'in');
    if(batch){i=end;li.append(groupCard(batch),element('span','time',timeText(new Date(batch[batch.length-1].date||Date.now()))));nodes.push(li);continue}
    li.append(m.file?attachment(m):element('div','bubble',m.body),element('span','time',timeText(date)));
    nodes.push(li);
  }
  if(!conversation.length&&peers.some(x=>x.id===peer))nodes.push(element('li','empty-chat',t('empty_chat')));
  const atBottom=list.scrollHeight-list.scrollTop-list.clientHeight<80;
  list.replaceChildren(...nodes);
  if(jump||atBottom)list.scrollTop=list.scrollHeight;
  if(chatShown()&&peers.some(x=>x.id===peer)&&markRead(peer,conversation))devices();
  trimThumbs();
}
// What the device list shows. The last-seen time of an online device changes on every poll but is not shown.
const shape=list=>JSON.stringify(list.map(p=>[p.id,p.name,p.type,p.online,p.removable,p.online?0:p.seen]));
async function updateState(){
  const owner=session?.id;
  const state=await api('state',{after:cursor});
  if(!owner||session?.id!==owner)return;
  const changed=shape(peers)!==shape(state.peers);peers=state.peers;
  // The list is kept so the devices and their history still show when the service cannot be reached.
  if(changed)localStorage.setItem('arcus.peers',JSON.stringify({owner,peers}));
  if(!peers.some(x=>x.id===peer))peer=sorted()[0]?.id||'';
  $('#me').textContent=state.name;$('#me').title=state.name;
  // Not while the settings are open: it would undo a name that is being changed.
  if($('#prefs').hidden||(!$('#alias').value&&document.activeElement!==$('#alias')))$('#alias').value=state.name;
  // The answer to this draft was lost, but it had arrived: do not leave it there to be sent again.
  if(draftId&&state.messages.some(m=>m.id===draftId)){draftId=null;$('#draft').value='';resize();$('#notice').textContent=''}
  if(state.messages.length){
    await records(state.messages);if(session?.id!==owner)return;
    const known=new Set(cache.map(m=>m.seq));cache=cache.concat(state.messages.filter(m=>!known.has(m.seq)));
    cursor=state.messages[state.messages.length-1].seq;active();
    await draw();devices();
  }
  else if(changed){devices();head()}
}
function savedPeers(){
  try{const saved=JSON.parse(localStorage.getItem('arcus.peers')||'null');
    if(saved?.owner===session?.id&&Array.isArray(saved.peers))return saved.peers.map(p=>({...p,online:false}))}catch{}
  return [];
}

// A connection problem stays on screen until the next request goes through.
let trouble='';
function sync(){
  if(!session)return Promise.resolve(false);
  if(!pendingSync){
    const slow=setTimeout(()=>{if(!$('#notice').textContent)$('#notice').textContent=t('connecting')},2000);
    pendingSync=updateState().then(()=>{
      if([trouble,t('connecting')].includes($('#notice').textContent))$('#notice').textContent='';
      trouble='';return true;
    }).catch(e=>{
      if($('#notice').textContent===t('connecting'))$('#notice').textContent='';
      error(e);if(e.network)trouble=e.message;return false;
    }).finally(()=>{clearTimeout(slow);pendingSync=null});
  }
  return pendingSync;
}

// ---- Sending -----------------------------------------------------------------------------------------------
const LIMIT=33554432;
function upload(body,name){
  // XMLHttpRequest instead of fetch: it reports upload progress for large attachments.
  return new Promise((resolve,reject)=>{
    const x=new XMLHttpRequest();x.open('POST','/api/send');
    x.setRequestHeader('Content-Type','application/json');x.setRequestHeader('Authorization','Bearer '+session.secret);
    // Give up when nothing moves for a minute, however long the whole upload takes on a slow connection.
    let stall=0;const wait=()=>{clearTimeout(stall);stall=setTimeout(()=>x.abort(),60000)};
    x.upload.onprogress=e=>{wait();if(e.lengthComputable)$('#notice').textContent=`${t('sending',name)} ${Math.round(e.loaded/e.total*100)}%`};
    x.onload=()=>{let data={};try{data=JSON.parse(x.responseText)}catch{}
      if(x.status>=200&&x.status<300)resolve(data);else if(x.status===401){reset();reject(Error(t('unpaired')))}else reject(Error(data.error?answer(data.error):unavailable(x.status)))};
    x.onerror=()=>reject(Error(t('offline')));
    x.onabort=()=>reject(Error(t('slow')));
    x.onloadend=()=>clearTimeout(stall);
    wait();x.send(JSON.stringify(body));
  });
}
const base64=file=>new Promise((resolve,reject)=>{const r=new FileReader();r.onload=()=>resolve(String(r.result).split(',')[1]||'');r.onerror=()=>reject(Error(t('unreadable')));r.readAsDataURL(file)});
// Every file keeps the device it was chosen for, whatever conversation is open when its turn comes. Files chosen while
// others are being sent wait in line.
const outbox=[];
let sending=false;
async function sendFiles(files){
  const list=[...files];$('#file').value='';if(!list.length||!peer)return;
  const big=list.find(f=>f.size>LIMIT);if(big){error(Error(t('too_big',big.name)));return}
  for(const file of list)outbox.push({file,to:peer});
  if(sending)return;
  sending=true;let sent=0,name='',failed=false;
  try{
    while(outbox.length){
      const {file,to}=outbox.shift();name=file.name;active();
      const data=await base64(file);if(!session)throw Error(t('unpaired'));
      await upload({to,id:uuid(),body:'',file:name,data},name);sent++;
    }
    $('#notice').textContent=sent>1?t('sent',sent):'';
  }catch(e){
    failed=true;
    const left=outbox.length;outbox.length=0;
    error(Error(session?t('not_sent',name,e.message)+(left?t('not_sent_rest',left):''):t('unpaired')));
  }finally{sending=false}
  // Only now: files chosen during this request start their own upload instead of waiting in a line nobody serves.
  if(!failed)try{await sync()}catch(e){error(e)}
}
function resize(){const d=$('#draft');d.style.height='auto';d.style.height=Math.min(d.scrollHeight,152)+'px'}

// Sending the same draft to the same device again after a timeout reuses its id: the service keeps one copy even if
// the first try arrived.
let draftId=null, draftTo='';
$('#compose').onsubmit=async e=>{
  e.preventDefault();const send=$('#compose button');if(send.disabled)return;
  const text=$('#draft').value;if(!text.trim())return;
  send.disabled=true;active();if(draftTo!==peer)draftId=null;draftId??=uuid();draftTo=peer;
  try{await api('send',{to:peer,id:draftId,body:text});draftId=null;
    // What was typed while the message was on its way stays.
    const now=$('#draft').value;$('#draft').value=now.startsWith(text)?now.slice(text.length):now;resize();$('#notice').textContent='';await sync()}
  catch(e){error(e)}finally{send.disabled=false;$('#draft').focus()}
};
// keyCode 229: in Safari the Enter that accepts a word of an input method (pinyin) no longer counts as composing.
$('#draft').addEventListener('keydown',e=>{if(e.key==='Enter'&&!e.shiftKey&&!e.isComposing&&e.keyCode!==229){e.preventDefault();submit($('#compose'))}});
$('#draft').addEventListener('input',()=>{draftId=null;resize()});
$('#draft').addEventListener('paste',e=>{const files=e.clipboardData?.files;if(files?.length){e.preventDefault();sendFiles(files)}});
$('#file').onchange=()=>sendFiles($('#file').files);
// Drop files anywhere on the conversation to send them.
let depth=0;
const hasFiles=e=>[...(e.dataTransfer?.types||[])].includes('Files');
$('#chat').addEventListener('dragenter',e=>{if(!hasFiles(e)||!peer)return;e.preventDefault();depth++;$('#drop').hidden=false});
$('#chat').addEventListener('dragover',e=>{if(hasFiles(e)&&peer)e.preventDefault()});
$('#chat').addEventListener('dragleave',()=>{if(--depth<=0){depth=0;$('#drop').hidden=true}});
$('#chat').addEventListener('drop',e=>{if(!hasFiles(e))return;e.preventDefault();depth=0;$('#drop').hidden=true;sendFiles(e.dataTransfer.files)});

// ---- Pairing, settings and refresh -------------------------------------------------------------------------
$('#refresh').onclick=async () => {
  if(!session){location.reload();return}
  const refresh=$('#refresh');refresh.disabled=true;refresh.setAttribute('aria-busy','true');
  try{if(await sync())$('#notice').textContent=t('refreshed')}
  finally{refresh.disabled=false;refresh.removeAttribute('aria-busy')}
};
$('#pairForm').onsubmit=async e=>{
  e.preventDefault();const button=$('#pairForm button');if(button.disabled)return;
  button.disabled=true;$('#notice').textContent='';
  try{
    await enter(await api('pair',{code:$('#code').value.replace(/\s/g,''),name:browserName()}));
  }catch(e){error(e);if(!link)newLink()}finally{button.disabled=false}
};
async function enter(identity){
  session=identity;localStorage.setItem('arcus.session',JSON.stringify(session));active();schedule();
  peers=[];cursor=0;cache=[];$('#code').value='';$('#notice').textContent='';link=null;clearTimeout(linkTimer);display();await sync();
}
// On a computer or tablet the page shows a QR code: a phone with Arcus scans it and, once its user agrees, this browser
// is in. A phone does not show it (it cannot scan its own screen). The 8-digit code works in any case, so when the
// link cannot be had the page just goes without it. The code is asked about every 3 s until it expires after 2 minutes,
// and not renewed by itself: a page left open must not use up the free service.
const SCANNABLE=matchMedia('(min-width:701px) and (min-height:501px)');
let link=null, linkTimer=0, linkTurn=0;
async function newLink(){
  const turn=++linkTurn;clearTimeout(linkTimer);link=null;$('#qr').replaceChildren();
  const wanted=!session&&SCANNABLE.matches;$('#pair').classList.toggle('scan',wanted);
  if(!wanted)return;
  scanShows('waiting');
  try{
    await qrLibrary();const got=await api('link',{name:browserName()});
    if(turn!==linkTurn||session)return;
    link=got;drawQr($('#qr'),location.origin+'/link#'+link.link);watchLink();
  }catch{if(turn===linkTurn)$('#pair').classList.remove('scan')}
}
function scanShows(state){
  const over=state==='expired'||state==='refused', text=$('#scanText');
  text.dataset.t={waiting:'scan',scanned:'scan_done',expired:'scan_expired',refused:'scan_refused'}[state];
  if(text.textContent!==t(text.dataset.t))text.textContent=t(text.dataset.t);
  $('#qr').classList.toggle('used',state!=='waiting');$('#scanNew').hidden=!over;
}
function watchLink(){
  clearTimeout(linkTimer);const mine=link;if(!mine||mine.over||session||document.hidden)return;
  linkTimer=setTimeout(async()=>{
    try{
      const {state,id}=await api('link-state',{},null,mine.secret);
      if(link!==mine||session)return;
      if(state==='connected'){await enter({id,secret:mine.secret});return}
      mine.over=state==='expired'||state==='refused';scanShows(state);
    }catch{}
    if(link===mine)watchLink();
  },3000);
}
const qrLibrary=()=>window.qrcode||new Promise((resolve,reject)=>{
  const s=document.createElement('script');s.src='/qrcode.js';s.onload=resolve;s.onerror=reject;document.head.append(s);
});
function drawQr(box,text){
  const qr=qrcode(0,'M');qr.addData(text);qr.make();
  const n=qr.getModuleCount(),m=4,ns='http://www.w3.org/2000/svg';let d='';
  for(let y=0;y<n;y++)for(let x=0;x<n;x++)if(qr.isDark(y,x))d+=`M${x+m} ${y+m}h1v1h-1z`;
  const svg=document.createElementNS(ns,'svg'),path=document.createElementNS(ns,'path');
  svg.setAttribute('viewBox',`0 0 ${n+2*m} ${n+2*m}`);svg.setAttribute('shape-rendering','crispEdges');path.setAttribute('d',d);
  svg.append(path);box.replaceChildren(svg);
}
$('#scanNew').onclick=newLink;
SCANNABLE.addEventListener?.('change',()=>{if(!session)newLink()});
// The QR code in the Arcus apps opens this page as …/#pair=12345678: pair right away and drop the code from the address.
function pairFromLink(){
  const linked=/^#pair=(\d{8})$/.exec(location.hash)?.[1];
  if(!linked)return;
  history.replaceState(null,'',location.pathname+location.search);
  if(session)$('#notice').textContent=t('already');
  else{$('#code').value=linked;submit($('#pairForm'))}
}
if(!/^#pair=\d{8}$/.test(location.hash))newLink();
pairFromLink();addEventListener('hashchange',pairFromLink);
function closeSettings(){$('#prefs').hidden=true;display();draw(true).catch(error)}
$('#settings').onclick=()=>{if($('#prefs').hidden){$('#prefs').hidden=false;display()}else closeSettings()};
$('#names').onsubmit=async e=>{e.preventDefault();try{await api('rename',{name:$('#alias').value});$('#me').textContent=$('#alias').value.trim();closeSettings();$('#notice').textContent=t('name_saved')}catch(e){error(e)}};
$('#leave').onclick=async()=>{
  if(!confirm(t('leave_1')))return;
  if(!confirm(t('leave_2')))return;
  const leave=$('#leave');leave.disabled=true;
  try{await api('leave');await reset();$('#notice').textContent=t('left')}catch(e){error(e)}finally{leave.disabled=false}
};
// Devices that have not been online for a week (an old identity after a reinstall, a retired computer) can be removed.
$('#remove').onclick=async()=>{
  const target=peers.find(x=>x.id===peer);if(!target)return;
  const since=target.seen?ago(target.seen):t('never_seen');
  if(!confirm(t('remove_ask',target.name,since)))return;
  try{await api('remove',{peer:target.id});peer='';$('#notice').textContent=t('removed',target.name);await sync();devices();await draw(true)}catch(e){error(e)}
};
$('#back').onclick=()=>{$('#workspace').classList.remove('opened');devices()};

// The language can be changed at any time, also while a conversation is open or a message is being written.
$('#language').value=language;translate();head();
$('#language').onchange=()=>{
  language=$('#language').value;try{localStorage.setItem('arcus.language',language)}catch{}
  // A message of the previous language would stay on screen: the next request shows it again if it still applies.
  $('#notice').textContent='';trouble='';translate();head();
  if(session){devices();draw().catch(error)}
};

// Start with what this browser already has (devices and history), then ask the service.
display();
if(session){
  peers=savedPeers();peer=sorted()[0]?.id||'';
  records().then(async rows=>{cache=rows;cursor=rows[rows.length-1]?.seq||0;devices();await draw(true);await sync();devices();await draw(true)}).catch(error);
}
// Ask the server often only while someone is using the page: every 3 s for 2 minutes after any activity,
// every 30 s when idle, and not at all while the tab is hidden. This keeps the free service within its limits.
let lastActivity=Date.now(), timer=0;
function active(){const idle=Date.now()-lastActivity>120000;lastActivity=Date.now();if(idle)schedule()}
function schedule(){
  clearTimeout(timer);
  if(document.hidden||!session)return;
  timer=setTimeout(async()=>{await sync();schedule()},Date.now()-lastActivity<120000?3000:30000);
}
for(const type of ['pointerdown','keydown','focus'])addEventListener(type,active,{passive:true});
document.addEventListener('visibilitychange',()=>{if(!document.hidden){lastActivity=Date.now();sync();watchLink()}schedule()});
schedule();
// "5 minutes ago" texts age even when nothing else changes.
setInterval(()=>{if(session&&!document.hidden){devices();head()}},60000);
