import { DurableObject } from 'cloudflare:workers';
import { api, tables, migrate } from './api.mjs';

export class Devices extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    const sql = ctx.storage.sql;
    for (const statement of tables) sql.exec(statement);
    const query = (statement,...args) => sql.exec(statement,...args.map(value =>
      value instanceof Uint8Array ? value.buffer.slice(value.byteOffset,value.byteOffset+value.byteLength) : value));
    this.store = {
      get:(...args)=>query(...args).toArray()[0],
      all:(...args)=>query(...args).toArray(),
      run:(...args)=>query(...args),
      transaction:fn=>ctx.storage.transactionSync(fn)
    };
    migrate(this.store.run);
  }
  fetch(request) {
    return api(request,this.store,this.env.NATIVE_KEY,request.headers.get('CF-Connecting-IP') || 'local');
  }
}
export default {
  async fetch(request,env) {
    const url = new URL(request.url);
    if (!url.pathname.startsWith('/api/')) return env.ASSETS.fetch(request);
    const response = await env.DEVICES.getByName('private-installation').fetch(request);
    const headers = new Headers(response.headers);
    headers.set('Cache-Control','no-store');
    headers.set('X-Content-Type-Options','nosniff');
    return new Response(response.body,{status:response.status,headers});
  }
};
