// Serves the desktop packages, which exceed the 25 MiB limit for static assets, from the private R2 bucket.
// Everything else on the site is a static asset and never reaches this Worker.
// Only these files are served, and only through this Worker (the bucket has no public URL), so R2 reads are
// bounded by the Workers request limit and stay within the free tier.
const VERSION = '1.0.4';
const FILES = {
  'Arcus-Windows-x64.zip': 'application/zip',
  'Arcus-Windows-arm64.zip': 'application/zip',
  'Arcus-Linux-x64.tar.gz': 'application/gzip',
  'Arcus-Linux-arm64.tar.gz': 'application/gzip'
};

// Search engine ownership files. Served here rather than as static assets, because static .html assets are
// redirected to the address without .html and verifiers expect the file itself at this exact path.
const VERIFICATION = {
  '/googlea397ef42e09d9b9c.html': 'google-site-verification: googlea397ef42e09d9b9c.html'
};

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (Object.hasOwn(VERIFICATION, url.pathname)) {
      return new Response(VERIFICATION[url.pathname], { headers: { 'content-type': 'text/html; charset=utf-8' } });
    }
    const match = url.pathname.match(/^\/downloads\/([A-Za-z0-9.-]+)$/);
    const name = match && match[1];
    if (!name || !Object.hasOwn(FILES, name)) return new Response('Not found', { status: 404 });
    if (request.method !== 'GET' && request.method !== 'HEAD') {
      return new Response('Method not allowed', { status: 405, headers: { allow: 'GET, HEAD' } });
    }
    const key = `${VERSION}/${name}`;
    const headers = new Headers({
      'content-type': FILES[name],
      'content-disposition': `attachment; filename="${name}"`,
      'accept-ranges': 'bytes',
      'cache-control': 'public, max-age=3600'
    });

    if (request.method === 'HEAD') {
      const head = await env.DOWNLOADS.head(key);
      if (!head) return new Response(null, { status: 404 });
      headers.set('etag', head.httpEtag);
      headers.set('content-length', String(head.size));
      return new Response(null, { headers });
    }

    let object, ignoreRange = false;
    try {
      object = await env.DOWNLOADS.get(key, { range: request.headers, onlyIf: request.headers });
    } catch (e) {
      // R2 rejects a Range it cannot satisfy (for example past the end of the file): answer 416, not a 500 page.
      // Any other failure is not the client's fault and stays an error.
      if (!request.headers.has('range')) throw e;
      const range = /^bytes=(\d*)-(\d*)$/i.exec(request.headers.get('range').trim());
      const valid = range && (range[1] !== '' || range[2] !== '') &&
        (range[1] === '' || range[2] === '' || Number(range[2]) >= Number(range[1]));
      if (!valid) {
        // An invalid or multi-part Range is ignored, as HTTP says: the whole file.
        object = await env.DOWNLOADS.get(key, { onlyIf: request.headers });
        ignoreRange = true;
      } else {
        const head = await env.DOWNLOADS.head(key);
        if (!head) return new Response('Not found', { status: 404 });
        // Only a start past the end (or an empty suffix) is the client's fault; anything else stays an error.
        const unsatisfiable = range[1] === '' ? Number(range[2]) === 0 : Number(range[1]) >= head.size;
        if (!unsatisfiable) throw e;
        return new Response(null, { status: 416, headers: { 'content-range': `bytes */${head.size}` } });
      }
    }
    if (!object) return new Response('Not found', { status: 404 });
    headers.set('etag', object.httpEtag);
    // A failed condition: 304 for If-None-Match / If-Modified-Since, 412 for If-Match / If-Unmodified-Since.
    if (!('body' in object)) {
      const strict = request.headers.has('if-match') || request.headers.has('if-unmodified-since');
      return new Response(null, { status: strict ? 412 : 304, headers });
    }

    const ranged = !ignoreRange && request.headers.has('range') && object.range;
    if (!ranged) {
      headers.set('content-length', String(object.size));
      return new Response(object.body, { headers });
    }
    let start = 0;
    let end = object.size - 1;
    const range = object.range;
    if (typeof range.suffix === 'number') start = Math.max(0, object.size - range.suffix);
    else {
      start = typeof range.offset === 'number' ? range.offset : 0;
      if (typeof range.length === 'number') end = Math.min(object.size - 1, start + range.length - 1);
    }
    headers.set('content-range', `bytes ${start}-${end}/${object.size}`);
    headers.set('content-length', String(end - start + 1));
    return new Response(object.body, { status: 206, headers });
  }
};
