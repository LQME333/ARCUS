'use strict';
// This computer's own certificate for encrypted connections to official LocalSend apps, which refuse clients without
// one. Any self-signed certificate will do, but it identifies the device, so each installation creates its own the
// first time it is needed and keeps it in the app's data folder, readable only by the user. Never used for the web
// service or GitHub.
const crypto = require('node:crypto');
const fs = require('node:fs');
const { promisify } = require('node:util');

// The few DER pieces an X.509 certificate needs.
const der = (tag, ...parts) => {
  const body = Buffer.concat(parts), n = body.length;
  return Buffer.concat([Buffer.from(n < 128 ? [tag, n] : n < 256 ? [tag, 0x81, n] : [tag, 0x82, n >> 8, n & 255]), body]);
};
const seq = (...parts) => der(0x30, ...parts);
const oid = hex => der(0x06, Buffer.from(hex, 'hex'));
const ECDSA_SHA256 = seq(oid('2a8648ce3d040302'));
const NAME = seq(der(0x31, seq(oid('550403'), der(0x0c, Buffer.from('Arcus'))))); // CN=Arcus
const VALIDITY = seq(der(0x17, Buffer.from('200101000000Z')), der(0x17, Buffer.from('491231235959Z'))); // fixed: a wrong clock does not matter

/** A new EC P-256 key and its self-signed certificate, as PEM. */
async function create() {
  const { privateKey, publicKey } = await promisify(crypto.generateKeyPair)('ec', { namedCurve: 'prime256v1' });
  const serial = crypto.randomBytes(16);
  serial[0] = serial[0] & 0x7f | 0x40; // positive, without leading zeros
  const extensions = der(0xa3, seq(seq(oid('551d13'), der(0x04, seq())))); // basic constraints: not an authority
  const body = seq(der(0xa0, der(0x02, Buffer.from([2]))), der(0x02, serial), ECDSA_SHA256, NAME, VALIDITY, NAME,
    publicKey.export({ type: 'spki', format: 'der' }), extensions);
  const signature = crypto.sign('sha256', body, privateKey);
  const cert = seq(body, ECDSA_SHA256, der(0x03, Buffer.from([0]), signature));
  return { key: privateKey.export({ type: 'pkcs8', format: 'pem' }),
    cert: `-----BEGIN CERTIFICATE-----\n${cert.toString('base64').match(/.{1,64}/g).join('\n')}\n-----END CERTIFICATE-----\n` };
}

/** With the certificate's SHA-256, the id LocalSend knows this computer by (upper case, like its own). */
const named = own => ({ ...own, fingerprint: crypto.createHash('sha256').update(new crypto.X509Certificate(own.cert).raw).digest('hex').toUpperCase() });

function read(file) {
  try {
    const text = fs.readFileSync(file, 'utf8');
    const part = name => (new RegExp(`-----BEGIN ${name}-----[\\s\\S]+?-----END ${name}-----\\n?`).exec(text) || [])[0];
    const key = part('PRIVATE KEY'), cert = part('CERTIFICATE');
    return new crypto.X509Certificate(cert).checkPrivateKey(crypto.createPrivateKey(key)) ? { key, cert } : null;
  } catch { return null; } // missing or damaged: a new one is created
}

/** The certificate kept in `file`, created if needed; without a file, or if it cannot be written, only for this run. */
async function identity(file) {
  const saved = file && read(file);
  if (saved) return named(saved);
  const made = await create();
  if (file) {
    const tmp = file + '.tmp';
    try {
      fs.rmSync(tmp, { force: true });
      fs.writeFileSync(tmp, made.key + made.cert, { mode: 0o600 });
      fs.renameSync(tmp, file);
    } catch { try { fs.rmSync(tmp, { force: true }); } catch {} }
  }
  return named(made);
}

module.exports = { identity };
