'use strict';
const $=s=>document.querySelector(s);
let session=JSON.parse(localStorage.getItem('arcus.session')||'null'), peer='', peers=[], cursor=0, pendingSync=null;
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
function display(){const connected=!!session;$('#pair').hidden=connected;$('#settings').hidden=!connected;$('#me').hidden=!connected;$('#workspace').hidden=!connected||!$('#prefs').hidden}
function error(e){$('#notice').textContent=e.message}
async function api(path,body={}){
  const response=await fetch('/api/'+path,{method:'POST',headers:{'Content-Type':'application/json',...(session?{Authorization:'Bearer '+session.secret}:{})},body:JSON.stringify(body)});
  if(!response.ok){if(response.status===401)await reset();throw Error((await response.json()).error)}
  return path==='file'?response.blob():response.json();
}
// Forget this browser's identity and its cached conversations, e.g. after removal from another device.
async function reset(){
  const owner=session?.id;
  session=null;localStorage.removeItem('arcus.session');peer='';peers=[];cursor=0;
  $('#prefs').hidden=true;$('ol').replaceChildren();$('nav').replaceChildren();$('#me').textContent='';
  $('#workspace').classList.remove('opened');display();
  if(!owner)return;
  try{
    const db=await database;
    await new Promise((resolve,reject)=>{
      const tx=db.transaction('records','readwrite');
      tx.objectStore('records').delete(IDBKeyRange.bound([owner,0],[owner,Number.MAX_SAFE_INTEGER]));
      tx.oncomplete=resolve;tx.onerror=tx.onabort=()=>reject(tx.error);
    });
  }catch{}
}
function button(label,fn){const b=document.createElement('button');b.textContent=label;b.onclick=fn;return b}
async function draw(){
  if(!session)return;
  const target=peers.find(x=>x.id===peer);
  $('#title').textContent=target?.name||'选择设备';$('#compose').hidden=!target;
  const items=await records();if(!session)return;
  const list=$('ol'), nodes=[];
  for(const m of items.filter(x=>x.sender===peer||x.recipient===peer)){
    const li=document.createElement('li');if(m.sender===session.id)li.className='out';
    if(m.file){li.append(button('↓ '+m.file,async()=>{try{const url=URL.createObjectURL(await api('file',{seq:m.seq}));const a=document.createElement('a');a.href=url;a.download=m.file;a.click();setTimeout(()=>URL.revokeObjectURL(url),2000)}catch(e){error(e)}}))}
    else li.textContent=m.body;nodes.push(li);
  }
  list.replaceChildren(...nodes);list.scrollTop=list.scrollHeight;
}
function devices(){const nav=$('nav');nav.replaceChildren();for(const p of peers){const b=button(p.name,()=>{peer=p.id;$('#workspace').classList.add('opened');devices();draw().catch(error)});b.setAttribute('aria-current',String(peer===p.id));nav.append(b)}}
async function updateState(){
    const state=await api('state',{after:cursor});
    const changed=JSON.stringify(peers)!==JSON.stringify(state.peers);peers=state.peers;
    if(!peers.some(x=>x.id===peer))peer=peers[0]?.id||'';
    $('#me').textContent=state.name;$('#me').title=state.name;
    if(document.activeElement!==$('#alias'))$('#alias').value=state.name;
    if(state.messages.length){await records(state.messages);cursor=state.messages.at(-1).seq}
    if(changed||state.messages.length){devices();await draw()}
}

function sync(){
  if(!session)return Promise.resolve(false);
  if(!pendingSync){
    pendingSync=updateState().then(()=>true).catch(e=>{error(e);return false})
      .finally(()=>{pendingSync=null});
  }
  return pendingSync;
}

$('#refresh').onclick=async () => {
  if(!session){location.reload();return}
  const refresh=$('#refresh');
  refresh.disabled=true;
  refresh.textContent='刷新中…';
  try {
    if(await sync()) $('#notice').textContent='已刷新';
  } finally {
    refresh.disabled=false;
    refresh.textContent='刷新';
  }
};
$('#pairForm').onsubmit=async e=>{e.preventDefault();try{session=await api('pair',{code:$('#code').value});localStorage.setItem('arcus.session',JSON.stringify(session));peers=[];cursor=0;$('#code').value='';$('#notice').textContent='';display();await sync()}catch(e){error(e)}};
$('#settings').onclick=()=>{$('#prefs').hidden=!$('#prefs').hidden;display()};
$('#names').onsubmit=async e=>{e.preventDefault();try{await api('rename',{name:$('#alias').value});$('#me').textContent=$('#alias').value.trim();$('#prefs').hidden=true;display();$('#notice').textContent='设备名称已保存'}catch(e){error(e)}};
$('#leave').onclick=async()=>{
  if(!confirm('删除此浏览器？\n\n它会从所有 Mac 和手机的设备列表中消失，服务器上它的消息和附件也会一并删除。'))return;
  if(!confirm('再次确认：删除后无法恢复。之后这个浏览器需要新的配对码才能再次使用。'))return;
  const leave=$('#leave');leave.disabled=true;
  try{await api('leave');await reset();$('#notice').textContent='此浏览器已删除'}catch(e){error(e)}finally{leave.disabled=false}
};
$('#back').onclick=()=>$('#workspace').classList.remove('opened');
$('#compose').onsubmit=async e=>{e.preventDefault();const send=$('#compose button');if(send.disabled)return;send.disabled=true;
 try{const f=$('#file').files[0], msg={to:peer,id:crypto.randomUUID(),body:$('#draft').value};
 if(f){if(f.size>33554432)throw Error('单文件上限为 32 MiB');msg.file=f.name;msg.data=await new Promise((resolve,reject)=>{const reader=new FileReader();reader.onload=()=>resolve(reader.result.split(',')[1]);reader.onerror=()=>reject(reader.error);reader.readAsDataURL(f)})}
 await api('send',msg);$('#draft').value='';$('#file').value='';$('#notice').textContent='';await sync()}catch(e){error(e)}finally{send.disabled=false}};
$('#file').onchange=()=>{$('#notice').textContent=$('#file').files[0]?.name||''};
display();if(session){records().then(async rows=>{cursor=rows.at(-1)?.seq||0;await sync();await draw()}).catch(error)}
setInterval(sync,2000);
