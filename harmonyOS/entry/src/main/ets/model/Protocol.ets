import { util } from '@kit.ArkTS';

export const PORT: number = 53317;
export const MULTICAST: string = '224.0.0.167';
export const CLIPBOARD_PORT: number = 53318;
export const ROOT: string = '/api/localsend/v2/';
export const MAX_FILES: number = 30;
export const UPLOAD_CHUNK: number = 4 * 1024 * 1024;
export const CHUNK: number = 256 * 1024;
/** Received data written at once, when that much is waiting. */
export const WRITE_BATCH: number = 4 * 1024 * 1024;
export const META_LIMIT: number = 64 * 1024;
export const HEADER_LIMIT: number = 16 * 1024;

export interface DeviceInfo {
  alias: string;
  version: string;
  deviceModel?: string;
  arcusFormFactor?: string;
  deviceType: string;
  fingerprint: string;
  port: number;
  protocol: string;
  download: boolean;
  announce?: boolean;
  arcusChat?: boolean;
}

export interface FileInfo {
  id: string;
  fileName: string;
  size: number;
  fileType: string;
}

export interface Prepare {
  info: DeviceInfo;
  files: Record<string, FileInfo>;
  arcusChunked?: boolean;
  arcusChat?: boolean;
}

export interface Prepared {
  sessionId: string;
  files: Record<string, string>;
  arcusChunkSize?: number;
  arcusReceipts?: boolean;
}

export interface UploadReceipt {
  offset: number;
  complete: boolean;
}

export interface Peer {
  info: DeviceInfo;
  host: string;
  lastSeen: number;
  online: boolean;
  /** Web devices only: the browser is closed. It can still be messaged; the service keeps messages for it. */
  away?: boolean;
}

export enum Phase {
  Waiting,
  Running,
  Complete,
  Rejected,
  Busy,
  Cancelled,
  Failed,
  /** The other device wanted none of the files, or only some of them. */
  Nothing,
  Partial,
  /** The other device asks for a PIN, which Arcus cannot give. */
  Pin,
  TooMany,
  /** The certificate of one of the two devices is not the expected one. */
  Insecure
}

export interface Transfer {
  id: string;
  peer: string;
  name: string;
  total: number;
  bytes: number;
  started: number;
  phase: Phase;
  incomingChat?: boolean;
}

export interface ReceivedFile {
  id: string;
  name: string;
  path: string;
  type: string;
}

export interface Offer {
  id: string;
  info: DeviceInfo;
  count: number;
  firstName: string;
  total: number;
}

/** Not an HTTP status that is ever received: the certificate of one side is not accepted. */
export const INSECURE: number = 495;

export class HttpError extends Error {
  status: number;
  constructor(status: number) {
    super(String(status));
    this.status = status;
  }
}

export function utf8(text: string): Uint8Array {
  return new util.TextEncoder().encodeInto(text);
}

export function text(bytes: Uint8Array): string {
  return util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(bytes);
}

/**
 * Checks a device description and fills in what LocalSend may leave out. With contacted (the answer to a register
 * request) the missing address data is what was contacted, and over TLS its certificate says which device it is.
 */
export function readDevice(info: DeviceInfo, contacted?: Peer): DeviceInfo {
  if (info === null || typeof info !== 'object') { throw new HttpError(400); }
  // "web" is only for the devices of the Arcus service.
  if (info.deviceType === null || info.deviceType === undefined || info.deviceType === 'web') { info.deviceType = ''; }
  if (info.deviceModel === null) { info.deviceModel = undefined; }
  if (info.protocol === null || info.protocol === undefined) { info.protocol = contacted?.info.protocol ?? 'http'; }
  if (contacted) {
    if (info.port === null || info.port === undefined) { info.port = contacted.info.port; }
    if (contacted.info.protocol === 'https') {
      info.protocol = 'https';
      info.fingerprint = contacted.info.fingerprint;
    }
  }
  if (!validDevice(info)) { throw new HttpError(400); }
  return info;
}

/** Arcus itself says "2.0" and http; LocalSend 2.x says up to "2.2", and https unless the user turned that off. */
function validDevice(info: DeviceInfo): boolean {
  return typeof info.alias === 'string' && typeof info.version === 'string' &&
    typeof info.fingerprint === 'string' && typeof info.deviceType === 'string' &&
    /^2(\.\d+)*$/.test(info.version) && (info.protocol === 'http' || info.protocol === 'https') && Number.isInteger(info.port) &&
    info.port >= 1 && info.port <= 65535 && info.alias.length > 0 &&
    utf8(info.alias).length <= 256 && info.fingerprint.length > 0 && utf8(info.fingerprint).length <= 128;
}

/** Controls that change the direction of text can disguise a file type ("exe.jpg" for "gpj.exe"). */
export function validName(name: string): boolean {
  return storedName(name) && !/[\u202a-\u202e\u2066-\u2069]/.test(name);
}

/** A name other devices accept: refused characters replaced, at most 220 bytes with its extension kept. */
export function safeName(name: string): string {
  const clean = name.replace(/[\/\\\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]/g, '_');
  if (utf8(clean).length <= 220) { return clean; }
  const dot = clean.lastIndexOf('.');
  const extension = dot > 0 && utf8(clean.slice(dot)).length <= 40 ? clean.slice(dot) : '';
  const letters = Array.from(clean.slice(0, clean.length - extension.length));
  let left = 220 - utf8(extension).length;
  let base = '';
  for (const letter of letters) {
    left -= utf8(letter).length;
    if (left < 0) { break; }
    base += letter;
  }
  return base + extension;
}

/** The rule for names already in a conversation: files received before validName became stricter must still open. */
export function storedName(name: string): boolean {
  return typeof name === 'string' && name !== '' && name !== '.' && name !== '..' &&
    utf8(name).length <= 220 && !/[\/\\\x00-\x1f\x7f-\x9f]/.test(name);
}

export function ipv4(host: string): boolean {
  const segments = host.split('.');
  return segments.length === 4 && segments.every((part: string): boolean => {
    return /^(0|[1-9]\d{0,2})$/.test(part) && Number(part) <= 255;
  });
}

/** Frame rates: motion the user starts runs at up to 120 Hz; the ambient background glow needs only 30. */
export const SMOOTH_RATE: ExpectedFrameRateRange = { min: 60, max: 120, expected: 120 };
export const AMBIENT_RATE: ExpectedFrameRateRange = { min: 0, max: 30, expected: 30 };
