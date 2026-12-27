import http from 'node:http';
import { DatabaseSync } from 'node:sqlite';
import { randomBytes } from 'node:crypto';
import { mkdirSync, readFileSync, writeFileSync, existsSync } from 'node:fs';
import { join } from 'node:path';
import { homedir } from 'node:os';
import { api, tables, migrate } from './api.mjs';

process.umask(0o077);
const dir = process.env.ARCUS_DATA || join(homedir(), '.arcus-web');
mkdirSync(dir, {recursive:true, mode:0o700});
const keyFile = join(dir,'native-key');
if (!existsSync(keyFile)) writeFileSync(keyFile, randomBytes(32).toString('hex'), {flag:'wx'});
const key = readFileSync(keyFile,'utf8').trim();
const db = new DatabaseSync(join(dir,'devices.db'));
db.exec('PRAGMA journal_mode=WAL');
for(const statement of tables) db.exec(statement);
const store = {
  get:(sql,...args)=>db.prepare(sql).get(...args),
  all:(sql,...args)=>db.prepare(sql).all(...args),
  run:(sql,...args)=>db.prepare(sql).run(...args),
  transaction(fn) { db.exec('BEGIN IMMEDIATE'); try{fn();db.exec('COMMIT')}catch(e){db.exec('ROLLBACK');throw e} }
};
migrate(store.run);
const assets=new Map([['/',['index.html','text/html']],['/app.js',['app.js','text/javascript']],['/lang.js',['lang.js','text/javascript']],['/style.css',['style.css','text/css']],['/arcus.png',['arcus.png','image/png']],['/link',['link.html','text/html']],['/link.js',['link.js','text/javascript']],['/qrcode.js',['qrcode.js','text/javascript']],['/.well-known/assetlinks.json',['.well-known/assetlinks.json','application/json']]]);
const server=http.createServer(async(req,res)=>{
  const reply=(status,data)=>{res.writeHead(status,{'Content-Type':'application/json; charset=utf-8'});res.end(JSON.stringify(data))};
  try{
    res.setHeader('Cache-Control','no-store');res.setHeader('X-Content-Type-Options','nosniff');
    res.setHeader('Referrer-Policy','no-referrer');res.setHeader('Content-Security-Policy',"default-src 'self'; img-src 'self' blob:; frame-ancestors 'none'; base-uri 'none'; form-action 'self'");
    // The page may be opened with a query string (…/?from=qr) or a fragment (#pair=…, which never reaches the server).
    const route=req.url, path=new URL(route,'http://localhost').pathname;
    if((req.method==='GET'||req.method==='HEAD') && assets.has(path)){
      const [file,mime]=assets.get(path);res.setHeader('Content-Type',mime+(mime.startsWith('text/')?'; charset=utf-8':''));
      res.end(req.method==='HEAD'?undefined:readFileSync(new URL('./public/'+file,import.meta.url)));return;
    }
    const response=await api(new Request('http://'+req.headers.host+route,{method:req.method,headers:req.headers,
      ...(req.method==='POST'?{body:req,duplex:'half'}:{})}), store,key,req.socket.remoteAddress);
    res.writeHead(response.status,Object.fromEntries(response.headers));res.end(Buffer.from(await response.arrayBuffer()));
  }catch{if(!res.headersSent)reply(500,{error:'服务暂时不可用'});else res.end()}
});
server.listen(Number(process.env.PORT||53821),process.env.ARCUS_BIND||'127.0.0.1',()=>console.log('Arcus Web listening on',server.address()));
