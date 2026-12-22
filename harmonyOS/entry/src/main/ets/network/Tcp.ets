import { socket } from '@kit.NetworkKit';
import { HttpError } from '../model/Protocol';

interface Waiter {
  resolve: () => void;
  reject: (error: HttpError) => void;
  timer: number;
}

export class Tcp {
  private sender: (data: ArrayBuffer) => Promise<void>;
  private closer: () => Promise<void>;
  private buffers: Uint8Array[] = [];
  private buffered: number = 0;
  /** The socket cannot be paused: more than this waiting to be read closes the connection. */
  private limit: number = 16 * 1024 * 1024;
  private waiting?: Waiter;
  private writes: Set<Waiter> = new Set();
  private ended: boolean = false;
  private closed: boolean = false;
  private endHandler?: () => void;

  private constructor(sender: (data: ArrayBuffer) => Promise<void>, closer: () => Promise<void>) {
    this.sender = sender;
    this.closer = closer;
  }

  static async connect(host: string, port: number, timeout: number, keepAlive: boolean = false): Promise<Tcp> {
    const client = socket.constructTCPSocketInstance();
    const wire = new Tcp((data: ArrayBuffer): Promise<void> => client.send({ data }),
      (): Promise<void> => client.close());
    client.on('message', (message: socket.SocketMessageInfo): void => wire.append(message.message));
    client.on('close', (): void => wire.end());
    client.on('error', (): void => wire.close());
    try {
      await client.bind({ address: '0.0.0.0', port: 0, family: 1 });
      await client.connect({ address: { address: host, port, family: 1 }, timeout });
      if (keepAlive) {
        await client.setExtraOptions({ keepAlive: true, TCPNoDelay: true });
      }
      return wire;
    } catch (error) {
      wire.close();
      throw new HttpError(500);
    }
  }

  static accept(connection: socket.TCPSocketConnection): Tcp {
    const wire = new Tcp((data: ArrayBuffer): Promise<void> => connection.send({ data }),
      (): Promise<void> => connection.close());
    connection.on('message', (message: socket.SocketMessageInfo): void => wire.append(message.message));
    connection.on('close', (): void => wire.end());
    connection.on('error', (): void => wire.close());
    return wire;
  }

  private append(buffer: ArrayBuffer): void {
    if (this.ended || buffer.byteLength === 0) { return; }
    if (this.buffered + buffer.byteLength > this.limit) {
      this.close();
      return;
    }
    this.buffers.push(new Uint8Array(buffer));
    this.buffered += buffer.byteLength;
    const waiter = this.waiting;
    if (waiter) {
      this.waiting = undefined;
      clearTimeout(waiter.timer);
      waiter.resolve();
    }
  }

  /** Whether something is here to be read without waiting. */
  get ready(): boolean { return this.buffered > 0; }

  /** An accepted file in one go: the network may be faster than the storage for a while. */
  expectFile(): void { this.limit = 96 * 1024 * 1024; }

  onEnd(handler?: () => void): void {
    if (this.ended) { handler?.(); }
    else { this.endHandler = handler; }
  }

  private end(): void {
    if (this.ended) { return; }
    this.ended = true;
    const failure = new HttpError(400);
    this.writes.forEach((write: Waiter): void => this.finishWrite(write, failure));
    const waiter = this.waiting;
    if (waiter) {
      this.waiting = undefined;
      clearTimeout(waiter.timer);
      waiter.reject(failure);
    }
    const handler = this.endHandler;
    this.endHandler = undefined;
    handler?.();
  }

  /** Ends the stream and closes the socket; also after the other side closed first, so the socket is released. */
  close(): void {
    this.end();
    if (this.closed) { return; }
    this.closed = true;
    this.closer().catch((): void => {});
  }

  async send(data: Uint8Array, timeout: number = 30000): Promise<void> {
    if (this.ended) { throw new HttpError(400); }
    // Copy only a view into a larger buffer (the socket would otherwise send the whole buffer).
    const packet = data.byteOffset === 0 && data.byteLength === data.buffer.byteLength ? data.buffer as ArrayBuffer :
      data.slice().buffer as ArrayBuffer;
    await new Promise<void>((resolve: () => void, reject: (error: HttpError) => void): void => {
      const timer = setTimeout((): void => this.close(), timeout);
      const write: Waiter = {
        resolve: (): void => resolve(), reject: (error: HttpError): void => reject(error), timer
      };
      this.writes.add(write);
      Promise.resolve().then((): Promise<void> => {
        if (this.ended) { throw new HttpError(400); }
        return this.sender(packet);
      }).then((): void => this.finishWrite(write))
        .catch((): void => this.finishWrite(write, new HttpError(500)));
    });
  }

  private finishWrite(write: Waiter, error?: HttpError): void {
    if (!this.writes.delete(write)) { return; }
    clearTimeout(write.timer);
    if (error) { write.reject(error); }
    else { write.resolve(); }
  }

  async chunk(maximum: number, timeout: number = 30000): Promise<Uint8Array> {
    if (this.buffered === 0) {
      if (this.ended) { throw new HttpError(400); }
      await new Promise<void>((resolve: () => void, reject: (error: HttpError) => void): void => {
        const timer = timeout > 0 ? setTimeout((): void => this.close(), timeout) : -1;
        this.waiting = { resolve: (): void => resolve(), reject: (error: HttpError): void => reject(error), timer };
      });
    }
    const head = this.buffers[0];
    const length = Math.min(maximum, head.length);
    const result = head.subarray(0, length);
    if (length === head.length) {
      this.buffers.shift();
    } else {
      this.buffers[0] = head.subarray(length);
    }
    this.buffered -= length;
    return result;
  }
}
