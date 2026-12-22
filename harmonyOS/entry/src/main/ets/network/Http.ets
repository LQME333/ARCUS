import { socket } from '@kit.NetworkKit';
import { CHUNK, HEADER_LIMIT, HttpError, META_LIMIT, Peer, ROOT, text, utf8 } from '../model/Protocol';
import { Tcp } from './Tcp';

export interface Request {
  route: string;
  query: Map<string, string>;
  length: number;
  expectsContinue: boolean;
  host: string;
}

function combine(first: Uint8Array, second: Uint8Array): Uint8Array {
  const result = new Uint8Array(first.length + second.length);
  result.set(first);
  result.set(second, first.length);
  return result;
}

export class HttpStream {
  readonly wire: Tcp;
  private buffer: Uint8Array = new Uint8Array(0);

  constructor(wire: Tcp) {
    this.wire = wire;
  }

  async head(timeout: number = 30000): Promise<string[]> {
    while (true) {
      for (let offset = 0; offset + 3 < this.buffer.length; offset++) {
        if (this.buffer[offset] === 13 && this.buffer[offset + 1] === 10 &&
          this.buffer[offset + 2] === 13 && this.buffer[offset + 3] === 10) {
          if (offset > HEADER_LIMIT) { throw new HttpError(400); }
          const lines = text(this.buffer.subarray(0, offset)).split('\r\n');
          this.buffer = this.buffer.subarray(offset + 4);
          return lines;
        }
      }
      if (this.buffer.length >= HEADER_LIMIT + 4) { throw new HttpError(400); }
      this.buffer = combine(this.buffer, await this.wire.chunk(HEADER_LIMIT, timeout));
    }
  }

  /** Whether something is here to be read without waiting. */
  get ready(): boolean { return this.buffer.length > 0 || this.wire.ready; }

  async read(maximum: number): Promise<Uint8Array> {
    if (this.buffer.length === 0) {
      return this.wire.chunk(Math.min(CHUNK, maximum));
    }
    const batch = this.buffer.subarray(0, maximum);
    this.buffer = this.buffer.subarray(batch.length);
    return batch;
  }

  async small(length: number): Promise<Uint8Array> {
    if (length > META_LIMIT) { throw new HttpError(413); }
    const result = new Uint8Array(length);
    for (let offset = 0; offset < length;) {
      const batch = await this.read(length - offset);
      result.set(batch, offset);
      offset += batch.length;
    }
    return result;
  }

  async metadata(request: Request): Promise<string> {
    if (request.length > META_LIMIT) { throw new HttpError(413); }
    if (request.expectsContinue) { await this.continue(); }
    return text(await this.small(request.length));
  }

  async continue(): Promise<void> {
    await this.wire.send(utf8('HTTP/1.1 100 Continue\r\n\r\n'));
  }

  async respond(status: number, data: Uint8Array = new Uint8Array(0)): Promise<void> {
    const reasons: Map<number, string> = new Map<number, string>([
      [200, 'OK'], [400, 'Bad Request'], [403, 'Forbidden'], [404, 'Not Found'],
      [409, 'Conflict'], [413, 'Content Too Large'], [417, 'Expectation Failed'], [500, 'Internal Server Error'],
      [503, 'Service Unavailable']
    ]);
    const mime = data.length > 0 ? 'Content-Type: application/json\r\n' : '';
    const header = `HTTP/1.1 ${status} ${reasons.get(status) ?? ''}\r\n` +
      `Connection: close\r\nContent-Length: ${data.length}\r\n${mime}\r\n`;
    await this.wire.send(combine(utf8(header), data));
  }
}

function headers(lines: string[]): Map<string, string> {
  const fields = new Map<string, string>();
  for (let i = 1; i < lines.length; i++) {
    const line = lines[i];
    const colon = line.indexOf(':');
    if (colon < 1 || !/^[!#$%&'*+.^_`|~0-9A-Za-z-]+$/.test(line.slice(0, colon))) {
      throw new HttpError(400);
    }
    const key = line.slice(0, colon).toLowerCase();
    if (key === 'transfer-encoding' || (key === 'content-length' && fields.has(key))) {
      throw new HttpError(400);
    }
    fields.set(key, line.slice(colon + 1).trim());
  }
  return fields;
}

function length(fields: Map<string, string>): number {
  const field = fields.get('content-length') ?? '0';
  const count = Number(field);
  if (!/^\d+$/.test(field) || !Number.isSafeInteger(count)) { throw new HttpError(400); }
  return count;
}

async function parse(stream: HttpStream, host: string): Promise<Request> {
  const lines = await stream.head();
  const first = lines[0].split(' ');
  if (first.length !== 3 || first[0] !== 'POST' || !first[1].startsWith('/') ||
    first[1].startsWith('//') || first[1].includes('#') || !/^HTTP\/1\.[01]$/.test(first[2])) {
    throw new HttpError(400);
  }
  const target = first[1].split('?');
  const fields = headers(lines);
  const expect = fields.get('expect');
  if (expect && expect.toLowerCase() !== '100-continue') { throw new HttpError(417); }
  const query = new Map<string, string>();
  if (target.length > 2) { throw new HttpError(400); }
  if (target[1]) {
    for (const field of target[1].split('&')) {
      const position = field.indexOf('=');
      if (position < 1) { throw new HttpError(400); }
      try {
        const key = decodeURIComponent(field.slice(0, position));
        if (query.has(key)) { throw new HttpError(400); }
        query.set(key, decodeURIComponent(field.slice(position + 1)));
      } catch (_) { throw new HttpError(400); }
    }
  }
  return { route: target[0], query, length: length(fields), expectsContinue: expect !== undefined, host };
}

export type Handler = (request: Request, stream: HttpStream) => Promise<void>;

export class HttpServer {
  private server?: socket.TCPSocketServer;
  private readonly handler: Handler;

  constructor(handler: Handler) {
    this.handler = handler;
  }

  async resume(port: number): Promise<void> {
    if (this.server) {
      // The system can invalidate a listening socket while the application is in the background.
      const state = await this.server.getState().catch((): undefined => undefined);
      if (state?.isBound && !state.isClose) { return; }
      await this.stop();
    }
    await this.start(port);
  }

  async start(port: number): Promise<void> {
    if (this.server) { return; }
    const server = socket.constructTCPSocketServerInstance();
    this.server = server;
    server.on('connect', (connection: socket.TCPSocketConnection): void => {
      this.handle(connection);
    });
    try {
      await server.listen({ address: '0.0.0.0', port, family: 1 });
      // The system hands over at most this much at a time, 8 KB unless told otherwise: a large file then came in more
      // events than this thread could take, and what waited grew until the connection was closed.
      await server.setExtraOptions({ receiveBufferSize: 256 * 1024 }).catch((): void => {});
      const address = await server.getLocalAddress();
      if (address.port !== port) { throw new HttpError(500); }
    } catch (error) {
      await this.stop();
      throw new HttpError(500);
    }
  }

  async stop(): Promise<void> {
    const server = this.server;
    this.server = undefined;
    if (server) {
      server.off('connect');
      await server.close().catch((): void => {});
    }
  }

  private async handle(connection: socket.TCPSocketConnection): Promise<void> {
    const wire = Tcp.accept(connection);
    const stream = new HttpStream(wire);
    try {
      const address = await connection.getRemoteAddress();
      const request = await parse(stream, address.address);
      await this.handler(request, stream);
    } catch (error) {
      try {
        await stream.respond(error instanceof HttpError ? error.status : 500);
      } catch (_) {}
    } finally {
      wire.close();
    }
  }
}

export class HttpClient {
  readonly wire: Tcp;
  private readonly http: HttpStream;

  private constructor(wire: Tcp) {
    this.wire = wire;
    this.http = new HttpStream(wire);
  }

  static async connect(peer: Peer, route: string, size: number,
    type: string = 'application/json'): Promise<HttpClient> {
    const wire = await Tcp.connect(peer.host, peer.info.port, 4000);
    try {
      await wire.send(utf8(`POST ${ROOT}${route} HTTP/1.1\r\nHost: ${peer.host}:${peer.info.port}\r\n` +
        `Content-Length: ${size}\r\nContent-Type: ${type}\r\nConnection: close\r\n\r\n`));
      return new HttpClient(wire);
    } catch (_) {
      wire.close();
      throw new HttpError(500);
    }
  }

  async reply(timeout: number = 90000): Promise<Uint8Array> {
    const lines = await this.http.head(timeout);
    const first = lines[0].split(' ');
    if (first.length < 2 || !/^HTTP\/1\.[01]$/.test(first[0])) { throw new HttpError(500); }
    const status = Number(first[1]);
    if (status !== 200) { throw new HttpError(status); }
    return this.http.small(length(headers(lines)));
  }

  static async post(peer: Peer, route: string, payload?: string, timeout: number = 90000): Promise<Uint8Array> {
    const body = payload === undefined ? new Uint8Array(0) : utf8(payload);
    const client = await HttpClient.connect(peer, route, body.length);
    try {
      if (body.length > 0) { await client.wire.send(body); }
      return await client.reply(timeout);
    } finally {
      client.wire.close();
    }
  }
}
