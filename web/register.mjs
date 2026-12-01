import {execFileSync} from 'node:child_process';
import {readFile, writeFile, mkdir, rename} from 'node:fs/promises';
import {randomBytes,randomUUID} from 'node:crypto';
import {homedir} from 'node:os';
import {join} from 'node:path';

const address=new URL(process.argv.slice(2).find(v=>!v.startsWith('--')) || 'https://arcus-transfer.arcus-lqme.workers.dev');
if(address.protocol!=='https:' && !(address.protocol==='http:' && ['localhost','127.0.0.1'].includes(address.hostname))) throw Error('需要 HTTPS 或本机服务地址');
const key=(await readFile(join(process.env.ARCUS_DATA||join(homedir(),'.arcus-web'),'native-key'),'utf8')).trim();
async function request(path,body,auth=key) {
  const response=await fetch(new URL('/api/'+path,address),{method:'POST',headers:{Authorization:'Bearer '+auth,'Content-Type':'application/json'},body:JSON.stringify(body),redirect:'error'});
  const result=await response.json();
  if(!response.ok)throw Error(result.error||'注册失败');
  return result;
}
if(process.argv.includes('--mac')) {
  const root=join(homedir(),'Library/Containers/app.arcus.transfer/Data/Library');
  const pref=join(root,'Preferences/app.arcus.transfer.plist');
  function setting(key) {
    return execFileSync('python3',['-c',
      'import plistlib,sys; print(plistlib.load(open(sys.argv[1],"rb")).get(sys.argv[2],""))',pref,key],{encoding:'utf8'}).trim();
  }
  const id=setting('arcus.fingerprint')?.toLowerCase();
  if(!id)throw Error('请先打开一次 Arcus');
  const dir=join(root,'Application Support/Arcus');
  await mkdir(dir,{recursive:true});
  const file=join(dir,'web-device.json');
  let saved;
  try {saved=JSON.parse(await readFile(file,'utf8'))} catch(e){if(e.code!=='ENOENT')throw e}
  if(saved && (saved.id!==id || saved.address!==address.origin))throw Error('已有其他设备或站点的配置');
  const existing=setting('arcus.webBase')===address.origin && setting('arcus.webSecret');
  if(!saved) {
    saved={address:address.origin,id,secret:existing||randomBytes(32).toString('hex')};
    const tmp=join(dir,'web-device.'+randomUUID());
    await writeFile(tmp,JSON.stringify(saved),{mode:0o600,flag:'wx'});
    await rename(tmp,file);
  }
  const name=setting('arcus.alias')||execFileSync('scutil',['--get','ComputerName'],{encoding:'utf8'}).trim();
  await request('enroll',{id,name,secret:saved.secret});
  console.log('Mac 已注册，可以直接打开配对页面。');
} else {
  console.log((await request('registration',{})).ticket);
}
