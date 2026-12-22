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
  TooMany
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

/** Checks a device description. "web" is only for the devices of the Arcus service. */
export function readDevice(info: DeviceInfo): DeviceInfo {
  if (info === null || typeof info !== 'object' || info.deviceType === 'web' || !validDevice(info)) { throw new HttpError(400); }
  return info;
}

/** Only Arcus devices: they all say arcusChat. LocalSend uses the same port and group and is left out. */
function validDevice(info: DeviceInfo): boolean {
  return info.arcusChat === true && typeof info.alias === 'string' &&
    typeof info.fingerprint === 'string' && typeof info.deviceType === 'string' &&
    info.version === '2.0' && info.protocol === 'http' && Number.isInteger(info.port) &&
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
