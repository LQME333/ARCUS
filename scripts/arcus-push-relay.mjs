import { constants, randomBytes, sign, timingSafeEqual } from 'node:crypto';
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { createServer } from 'node:http';
import { homedir } from 'node:os';
import { join } from 'node:path';

const ownDirectory = join(homedir(), '.config', 'arcus-push');
const pairingsPath = join(ownDirectory, 'devices.json');
const arcusDirectory = join(homedir(), 'Library', 'Containers', 'app.arcus.transfer', 'Data',
  'Library', 'Application Support', 'Arcus');
const localConfig = join(arcusDirectory, 'push-relay.json');
const isPeer = value => typeof value === 'string' && /^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(value);
const isToken = value => typeof value === 'string' && /^[!-~]{16,512}$/.test(value);
const validProject = value => typeof value === 'string' && /^[0-9]{1,32}$/.test(value);

function readJson(path) {
  return JSON.parse(readFileSync(path, 'utf8'));
}

function pairings() {
  try {
    return readJson(pairingsPath);
  } catch (error) {
    if (error.code !== 'ENOENT') throw error;
    return {};
  }
}

function writePrivateJson(path, value) {
  writeFileSync(path, JSON.stringify(value) + '\n', { mode: 0o600 });
}

function relaySecret() {
  try {
    const { secret } = readJson(localConfig);
    if (typeof secret === 'string' && /^[a-f0-9]{64}$/.test(secret)) return secret;
    throw new Error('Invalid local relay credentials.');
  } catch (error) {
    if (error.code !== 'ENOENT') throw error;
    const secret = randomBytes(32).toString('hex');
    mkdirSync(arcusDirectory, { recursive: true, mode: 0o700 });
    writePrivateJson(localConfig, { secret });
    return secret;
  }
}

function authorization(key) {
  const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url');
  const issued = Math.floor(Date.now() / 1000);
  const header = encode({ kid: key.key_id, typ: 'JWT', alg: 'PS256' });
  const payload = encode({
    iss: key.sub_account,
    aud: 'https://oauth-login.cloud.huawei.com/oauth2/v3/token',
    iat: issued,
    exp: issued + 3600,
  });
  const message = `${header}.${payload}`;
  const signature = sign('sha256', Buffer.from(message), {
    key: key.private_key.replace(/\\n/g, '\n'),
    padding: constants.RSA_PKCS1_PSS_PADDING,
    saltLength: constants.RSA_PSS_SALTLEN_DIGEST,
  });
  return `${message}.${signature.toString('base64url')}`;
}

const descriptions = {
  zh: '有待接收的内容。打开 Arcus 连接你的 Mac。',
  es: 'Hay contenido pendiente. Abre Arcus para conectar con tu Mac.',
  en: 'Transfers are waiting. Open Arcus to connect to your Mac.',
};

async function sendPush(project, key, token, language, category, test) {
  const response = await fetch(`https://push-api.cloud.huawei.com/v3/${project}/messages:send`, {
    method: 'POST',
    redirect: 'error',
    signal: AbortSignal.timeout(8000),
    headers: {
      'Authorization': 'Bearer ' + authorization(key),
      'Content-Type': 'application/json',
      'push-type': '0',
    },
    body: JSON.stringify({
      payload: { notification: {
        title: 'Arcus',
        body: descriptions[language],
        category,
        clickAction: { actionType: 0 },
        foregroundShow: true,
      } },
      target: { token: [token] },
      pushOptions: { testMessage: test, ttl: 600 },
    }),
  });
  const reply = await response.json().catch(() => ({}));
  const code = String(reply.code ?? '');
  if (response.ok && code === '80000000') return true;
  console.error('Huawei rejected the notification.', response.status, /^[0-9]{8}$/.test(code) ? code : '');
  return false;
}

function tokenMatches(expected, supplied) {
  if (typeof supplied !== 'string') return false;
  const candidate = Buffer.from(supplied);
  return candidate.length === expected.length && timingSafeEqual(candidate, expected);
}

function serve(project, keyPath, language, category, test) {
  if (!validProject(project) || !Object.hasOwn(descriptions, language)
      || !/^[A-Z][A-Z_]{1,31}$/.test(category)) throw new Error('Invalid project ID, language, or category.');
  const key = readJson(keyPath);
  if (!['key_id', 'sub_account', 'private_key'].every(field => typeof key[field] === 'string' && key[field])) {
    throw new Error('Expected an AppGallery Connect service account key.');
  }
  authorization(key);
  const secret = Buffer.from('Bearer ' + relaySecret());
  const sending = new Set();
  const sentAt = new Map();
  const server = createServer({ requestTimeout: 10000, headersTimeout: 5000 }, async (request, response) => {
    const finish = code => { response.writeHead(code); response.end(); };
    if (request.method !== 'POST' || request.url !== '/notify') return finish(404);
    if (!tokenMatches(secret, request.headers.authorization)) return finish(401);
    if (!/^[1-9]\d{0,2}$/.test(request.headers['content-length'] ?? '')) return finish(400);
    try {
      let body = '';
      for await (const chunk of request) {
        body += chunk;
        if (body.length > 256) return finish(413);
      }
      let peer = JSON.parse(body).peer;
      if (!isPeer(peer)) return finish(400);
      peer = peer.toLowerCase();
      const token = pairings()[peer];
      if (!isToken(token)) return finish(404);
      if (Date.now() - (sentAt.get(peer) ?? 0) < 60_000) return finish(429);
      if (sending.has(peer)) return finish(409);
      sending.add(peer);
      try {
        if (!await sendPush(project, key, token, language, category, test)) return finish(502);
        sentAt.set(peer, Date.now());
        console.log('Huawei accepted an Arcus notification.', new Date().toISOString());
        finish(204);
      } finally {
        sending.delete(peer);
      }
    } catch {
      finish(502);
    }
  });
  server.listen(53586, '127.0.0.1', () => console.log('Arcus notification relay is listening on this Mac.'));
}

try {
  const [command, ...args] = process.argv.slice(2);
  if (command === 'pair' && args.length === 1) {
    const { peer, token } = readJson(args[0]);
    if (!isPeer(peer) || !isToken(token)) throw new Error('Invalid Arcus pairing code.');
    mkdirSync(ownDirectory, { recursive: true, mode: 0o700 });
    writePrivateJson(pairingsPath, { ...pairings(), [peer.toLowerCase()]: token });
    console.log('Paired a Huawei device for notifications.');
  } else if (command === 'forget' && args.length === 1 && isPeer(args[0])) {
    const devices = pairings();
    delete devices[args[0].toLowerCase()];
    mkdirSync(ownDirectory, { recursive: true, mode: 0o700 });
    writePrivateJson(pairingsPath, devices);
  } else if (command === 'serve' && args.length >= 2 && args.length <= 5) {
    const [project, keyPath, language = 'en', category = 'MARKETING', mode = '--test'] = args;
    if (mode !== '--test' && mode !== '--production') throw new Error('Invalid notification mode.');
    serve(project, keyPath, language, category, mode === '--test');
  } else {
    throw new Error('Use pair <pairing.json>, forget <device UUID>, or serve <project ID> <service-key.json> [en|es|zh] [category] [--test|--production].');
  }
} catch (error) {
  console.error(error instanceof SyntaxError ? 'Invalid JSON configuration.' : error.message);
  process.exitCode = 1;
}
