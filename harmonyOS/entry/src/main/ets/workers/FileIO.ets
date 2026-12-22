import { taskpool } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';

@Concurrent
function readBlock(fd: number, offset: number, size: number): ArrayBuffer {
  const block = new ArrayBuffer(size);
  const count = fs.readSync(fd, block, { offset, length: size });
  return count === size ? block : block.slice(0, count);
}

@Concurrent
function writeBlocks(fd: number, offset: number, blocks: ArrayBuffer[]): void {
  let position = offset;
  for (const block of blocks) {
    let written = 0;
    while (written < block.byteLength) {
      const remaining = written === 0 ? block : block.slice(written);
      const count = fs.writeSync(fd, remaining, { offset: position, length: remaining.byteLength });
      if (count <= 0) { throw new Error('write'); }
      written += count;
      position += count;
    }
  }
}

export async function read(fd: number, offset: number, size: number): Promise<Uint8Array> {
  return new Uint8Array((await taskpool.execute(readBlock, fd, offset, size)) as ArrayBuffer);
}

/** Writes the blocks one after another. They are given away: only a view into a larger buffer is copied. */
export async function write(fd: number, offset: number, blocks: Uint8Array[]): Promise<void> {
  if (blocks.length === 0) { return; }
  await taskpool.execute(writeBlocks, fd, offset, blocks.map((block: Uint8Array): ArrayBuffer =>
    (block.byteLength === block.buffer.byteLength ? block : block.slice()).buffer as ArrayBuffer));
}
