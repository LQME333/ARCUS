import { taskpool } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';

@Concurrent
function readBlock(fd: number, offset: number, size: number): ArrayBuffer {
  const block = new ArrayBuffer(size);
  const count = fs.readSync(fd, block, { offset, length: size });
  return count === size ? block : block.slice(0, count);
}

@Concurrent
function writeBlock(fd: number, offset: number, block: ArrayBuffer): void {
  let written = 0;
  while (written < block.byteLength) {
    const remaining = written === 0 ? block : block.slice(written);
    const count = fs.writeSync(fd, remaining, { offset: offset + written, length: remaining.byteLength });
    if (count <= 0) { throw new Error('write'); }
    written += count;
  }
}

export async function read(fd: number, offset: number, size: number): Promise<Uint8Array> {
  return new Uint8Array((await taskpool.execute(readBlock, fd, offset, size)) as ArrayBuffer);
}

export async function write(fd: number, offset: number, block: Uint8Array): Promise<void> {
  await taskpool.execute(writeBlock, fd, offset, block.slice().buffer as ArrayBuffer);
}
