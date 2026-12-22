import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import { storedName, utf8 } from '../model/Protocol';

export const CHAT_ROUTE: string = 'arcus-chat';
export const CHAT_TEXT_LIMIT: number = 4096;

export interface ChatEnvelope {
  id: string;
  sender: string;
  text: string;
}

export interface ChatRecord {
  id: string;
  date: number;
  outgoing: boolean;
  kind: string;
  body: string;
  bytes: number;
}

interface ChatAppendResult {
  records: ChatRecord[];
  inserted: boolean;
}

const UUID_PATTERN: RegExp = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Record ids become file names in the conversation folder, so only UUIDs are accepted. */
export function validRecordId(id: string): boolean { return typeof id === 'string' && UUID_PATTERN.test(id); }

export function validChat(value: ChatEnvelope): boolean {
  return value !== null && typeof value === 'object' && typeof value.id === 'string' && UUID_PATTERN.test(value.id) &&
    typeof value.sender === 'string' && typeof value.text === 'string' && value.text.trim() !== '' &&
    utf8(value.text).length <= CHAT_TEXT_LIMIT;
}

export function chatKind(filename: string, mime: string): string {
  const ext = filename.slice(filename.lastIndexOf('.') + 1).toLowerCase();
  if (ext === 'pdf') { return 'pdf'; }
  if (['xls', 'xlsx', 'xlsm', 'csv', 'tsv', 'ods', 'numbers'].includes(ext)) { return 'spreadsheet'; }
  if (['doc', 'docx', 'odt', 'rtf', 'txt', 'md', 'pages', 'ppt', 'pptx', 'key'].includes(ext)) { return 'document'; }
  if (['zip', 'rar', '7z', 'gz', 'tar', 'bz2', 'xz'].includes(ext)) { return 'archive'; }
  if (mime.startsWith('image/') ||
    ['jpg', 'jpeg', 'jpe', 'jfif', 'png', 'webp', 'gif', 'heic', 'heif', 'bmp', 'tif', 'tiff', 'avif'].includes(ext)) {
    return 'image';
  }
  if (mime.startsWith('video/') || ['mp4', 'mov', 'mkv', 'avi', 'm4v', 'webm', '3gp'].includes(ext)) { return 'video'; }
  if (mime.startsWith('audio/') || ['mp3', 'm4a', 'aac', 'flac', 'wav', 'ogg'].includes(ext)) { return 'audio'; }
  return 'other';
}

/** From this many files in a row on, they are shown as one card (the same rule on every platform). */
export const GROUP_MIN: number = 6;
export interface ChatItem { key: string; records: ChatRecord[]; }
/** Files in a row, all sent or all received, each within a minute of the one before, are one batch. */
export function chatItems(list: ChatRecord[]): ChatItem[] {
  const items: ChatItem[] = [];
  let run: ChatRecord[] = [];
  const one = (record: ChatRecord): ChatItem => ({ key: record.id + (record.outgoing ? 'sent' : 'received'), records: [record] });
  const flush = (): void => {
    if (run.length >= GROUP_MIN) {
      items.push({ key: 'group-' + run[0].id + '-' + run.length, records: run });
    } else {
      run.forEach((record: ChatRecord): void => { items.push(one(record)); });
    }
    run = [];
  };
  for (const record of list) {
    if (record.kind === 'text') { flush(); items.push(one(record)); continue; }
    const last = run.length > 0 ? run[run.length - 1] : undefined;
    if (last && (last.outgoing !== record.outgoing || record.date - last.date > 60000)) { flush(); }
    run.push(record);
  }
  flush();
  return items;
}

/** Older versions stored some photos (for example .jpe or .heif sent as plain files) as "other". */
export function shownKind(record: ChatRecord): string {
  return record.kind === 'other' ? chatKind(record.body, '') : record.kind;
}

export class ConversationStore {
  private readonly root: string;
  private readonly cache: Map<string, ChatRecord[]> = new Map();
  private queue: Promise<void> = Promise.resolve();

  constructor(root: string) { this.root = root; }

  private directory(peer: string): string {
    const key = new util.Base64Helper().encodeToStringSync(utf8(peer))
      .replace(/\//g, '_').replace(/\+/g, '-').replace(/=+$/, '');
    return this.root + '/' + key;
  }

  attachment(peer: string, record: ChatRecord): string {
    if (typeof peer !== 'string' || peer === '' || record.kind === 'text' ||
      !UUID_PATTERN.test(record.id) || !storedName(record.body)) { return ''; }
    return this.directory(peer) + '/' + record.id + '/' + record.body;
  }

  async records(peer: string): Promise<ChatRecord[]> {
    await this.queue;
    return this.load(peer);
  }

  private async load(peer: string): Promise<ChatRecord[]> {
    const cached = this.cache.get(peer);
    if (cached) { return cached; }
    const root = this.directory(peer);
    const records: ChatRecord[] = [];
    const names = await fs.listFile(root).catch((): string[] => []);
    for (const name of names) {
      if (!/^[0-9a-f-]{36}-(sent|received)\.json$/i.test(name)) { continue; }
      try {
        const record = JSON.parse(await fs.readText(root + '/' + name)) as ChatRecord;
        if (UUID_PATTERN.test(record.id)) { records.push(record); }
      } catch (_) {}
    }
    records.sort((a: ChatRecord, b: ChatRecord): number => a.date - b.date);
    this.cache.set(peer, records);
    return records;
  }

  append(peer: string, record: ChatRecord, source: string = '', moveAttachment: boolean = false):
    Promise<ChatAppendResult> {
    const work = this.queue.then(async (): Promise<ChatAppendResult> => {
      if (!validRecordId(record.id)) { throw new Error('Invalid conversation record'); }
      const history = await this.load(peer);
      if (history.some((entry: ChatRecord): boolean => entry.id.toLowerCase() === record.id.toLowerCase() &&
        entry.outgoing === record.outgoing)) { return { records: history, inserted: false }; }
      const root = this.directory(peer);
      if (!await fs.access(root)) { await fs.mkdir(root, true); }
      const local = this.attachment(peer, record);
      const folder = root + '/' + record.id;
      const key = record.id + (record.outgoing ? '-sent' : '-received');
      const temporary = root + '/' + key + '.part';
      try {
        if (source !== '') {
          if (local === '') { throw new Error('Invalid conversation attachment'); }
          await fs.mkdir(folder, true);
          if (moveAttachment) {
            await fs.rename(source, local);
          } else {
            const input = await fs.open(source, fs.OpenMode.READ_ONLY);
            try {
              const output = await fs.open(local, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
              try { await fs.copyFile(input.fd, output.fd); } finally { await fs.close(output); }
            } finally { await fs.close(input); }
          }
        }
        const output = await fs.open(temporary, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
        try {
          const payload = utf8(JSON.stringify(record));
          if (await fs.write(output.fd, payload.buffer as ArrayBuffer) !== payload.byteLength) {
            throw new Error('Incomplete conversation record');
          }
        } finally { await fs.close(output); }
        await fs.rename(temporary, root + '/' + key + '.json');
        const next = [...history, record];
        this.cache.set(peer, next);
        return { records: next, inserted: true };
      } catch (_) {
        if (source !== '' && local !== '') { await fs.rmdir(folder).catch((): void => {}); }
        await fs.unlink(temporary).catch((): void => {});
        throw new Error('Conversation write failed');
      }
    });
    this.queue = work.then((): void => {}, (): void => {});
    return work;
  }

  clear(peer: string): Promise<void> {
    const work = this.queue.then(async (): Promise<void> => {
      const root = this.directory(peer);
      if (await fs.access(root)) { await fs.rmdir(root); }
      this.cache.set(peer, []);
    });
    this.queue = work.catch((): void => {});
    return work;
  }
}
