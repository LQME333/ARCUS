import { util } from '@kit.ArkTS';

export const PORT: number = 53317;
export const MULTICAST: string = '224.0.0.167';
export const CLIPBOARD_PORT: number = 53318;
export const ROOT: string = '/api/localsend/v2/';
export const MAX_FILES: number = 30;
export const UPLOAD_CHUNK: number = 4 * 1024 * 1024;
export const CHUNK: number = 256 * 1024;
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
  Failed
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

export function validDevice(info: DeviceInfo): boolean {
  return info !== null && typeof info === 'object' && typeof info.alias === 'string' &&
    typeof info.fingerprint === 'string' && typeof info.deviceType === 'string' &&
    info.version === '2.0' && info.protocol === 'http' && Number.isInteger(info.port) &&
    info.port >= 1 && info.port <= 65535 && info.alias.length > 0 &&
    utf8(info.alias).length <= 256 && info.fingerprint.length > 0 && utf8(info.fingerprint).length <= 128;
}

export function validName(name: string): boolean {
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
