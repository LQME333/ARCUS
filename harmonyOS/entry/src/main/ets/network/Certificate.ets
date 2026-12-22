import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { DeviceInfo, HttpError, INSECURE, Peer, utf8 } from '../model/Protocol';

/** The certificate Arcus shows to LocalSend devices with encryption on: they refuse a client without one. */
export interface Identity {
  key: string;
  certificate: string;
  /** SHA-256 of the certificate: the name LocalSend knows this device by when the connection is encrypted. */
  fingerprint: string;
}

interface StoredIdentity {
  identity: Identity;
  hash: string;
}

/** A P-256 public key in X.509 form always starts with these bytes; the 64 bytes of the point follow. */
const P256: number[] = [0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01, 0x06, 0x08, 0x2a,
  0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00, 0x04];
const ECDSA_SHA256: number[] = [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x02];
const COMMON_NAME: number[] = [0x55, 0x04, 0x03];

export function sha256(bytes: Uint8Array): string {
  try {
    const md = cryptoFramework.createMd('SHA256');
    md.updateSync({ data: bytes });
    let digest = '';
    md.digestSync().data.forEach((byte: number): void => { digest += byte.toString(16).padStart(2, '0'); });
    return digest.toUpperCase();
  } catch (_) {}
  throw new HttpError(INSECURE);
}

/** One DER element: its type, the length of its contents and the contents. */
function der(tag: number, ...parts: Uint8Array[]): Uint8Array {
  const length = parts.reduce((sum: number, part: Uint8Array): number => sum + part.length, 0);
  const head = length < 128 ? [tag, length] : length < 256 ? [tag, 0x81, length] : [tag, 0x82, length >> 8, length & 255];
  const result = new Uint8Array(head.length + length);
  result.set(head);
  let offset = head.length;
  for (const part of parts) {
    result.set(part, offset);
    offset += part.length;
  }
  return result;
}

function pem(label: string, bytes: Uint8Array): string {
  const lines = new util.Base64Helper().encodeToStringSync(bytes).match(/.{1,64}/g) ?? [];
  return `-----BEGIN ${label}-----\n${lines.join('\n')}\n-----END ${label}-----\n`;
}

/** A self-signed certificate for a new key. Its dates are fixed, so a device with a wrong clock is no problem. */
async function create(): Promise<Identity> {
  try {
    const pair = await cryptoFramework.createAsyKeyGenerator('ECC256').generateKeyPair();
    const publicKey = pair.pubKey.getEncodedDer('X509|UNCOMPRESSED').data;
    if (publicKey.length !== 91 || P256.some((byte: number, i: number): boolean => publicKey[i] !== byte)) {
      throw new Error('Unexpected public key');
    }
    const serial = util.generateRandomBinaryUUID();
    serial[0] = (serial[0] & 0x3f) | 0x40;
    const algorithm = der(0x30, der(0x06, new Uint8Array(ECDSA_SHA256)));
    const name = der(0x30, der(0x31, der(0x30, der(0x06, new Uint8Array(COMMON_NAME)), der(0x0c, utf8('Arcus')))));
    const validity = der(0x30, der(0x17, utf8('200101000000Z')), der(0x17, utf8('491231235959Z')));
    const contents = der(0x30, der(0xa0, der(0x02, new Uint8Array([2]))), der(0x02, serial), algorithm, name, validity,
      name, publicKey);
    const signer = cryptoFramework.createSign('ECC256|SHA256');
    await signer.init(pair.priKey);
    const signature = (await signer.sign({ data: contents })).data;
    const certificate = der(0x30, contents, algorithm, der(0x03, new Uint8Array([0]), signature));
    return {
      key: pem('PRIVATE KEY', pair.priKey.getEncodedDer('PKCS8').data),
      certificate: pem('CERTIFICATE', certificate),
      fingerprint: sha256(certificate)
    };
  } catch (_) {}
  throw new HttpError(INSECURE);
}

async function load(path: string): Promise<Identity | undefined> {
  try {
    const stored = JSON.parse(await fs.readText(path)) as StoredIdentity;
    return stored.hash === sha256(utf8(JSON.stringify(stored.identity))) ? stored.identity : undefined;
  } catch (_) { return undefined; }
}

/** Without space to keep it, it still serves until Arcus closes. */
async function save(path: string, identity: Identity): Promise<void> {
  try {
    const stored: StoredIdentity = { identity: identity, hash: sha256(utf8(JSON.stringify(identity))) };
    const temporary = path + '.part';
    const file = await fs.open(temporary, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
    try { await fs.write(file.fd, utf8(JSON.stringify(stored)).buffer as ArrayBuffer); }
    finally { await fs.close(file); }
    await fs.rename(temporary, path);
  } catch (_) {}
}

/** Created once, on the first encrypted connection, and kept in the private folder of the app: every device has its own. */
export class ClientCertificate {
  private static path: string = '';
  private static current?: Promise<Identity>;
  private static fingerprint: string = '';

  static setFolder(folder: string): void {
    ClientCertificate.path = folder + '/client-certificate.json';
    load(ClientCertificate.path).then((stored: Identity | undefined): void => {
      if (stored && ClientCertificate.fingerprint === '') { ClientCertificate.fingerprint = stored.fingerprint; }
    });
  }

  /** A device seen with this fingerprint is this one. */
  static isOwn(fingerprint: string): boolean {
    return ClientCertificate.fingerprint !== '' && fingerprint.toUpperCase() === ClientCertificate.fingerprint;
  }

  /**
   * What Arcus says about itself when it offers files. LocalSend refuses them over TLS unless the fingerprint is the one
   * of the certificate it is shown. Everywhere else, also in register, Arcus keeps its usual one: with two, LocalSend
   * would list it twice.
   */
  static async introduce(info: DeviceInfo, peer: Peer): Promise<DeviceInfo> {
    if (peer.info.protocol === 'https') { info.fingerprint = (await ClientCertificate.get()).fingerprint; }
    return info;
  }

  static get(): Promise<Identity> {
    const current = ClientCertificate.current ?? ClientCertificate.open();
    ClientCertificate.current = current;
    // A failure is not kept: the next connection tries again.
    current.catch((): void => { ClientCertificate.current = undefined; });
    return current;
  }

  private static async open(): Promise<Identity> {
    const stored = await load(ClientCertificate.path);
    const identity = stored ?? await create();
    ClientCertificate.fingerprint = identity.fingerprint;
    if (stored) { return stored; }
    await save(ClientCertificate.path, identity);
    return identity;
  }
}
