import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';

/** 串行队列化 JSON 原子落盘器（0700 目录 + 0600 文件权限，避免并发写覆盖与主链路阻塞） */
export class QueuedJsonFileWriter {
  private readonly filePath: string;
  private readonly serialize: () => string;
  private readonly onError?: (filePath: string, error: unknown) => void;
  private inFlight: Promise<void> | null = null;
  private dirty = false;
  private dirReady = false;

  constructor(
    filePath: string,
    serialize: () => string,
    onError?: (filePath: string, error: unknown) => void,
  ) {
    this.filePath = filePath;
    this.serialize = serialize;
    this.onError = onError;
  }

  enqueue(): void {
    this.dirty = true;
    if (this.inFlight) return;
    this.inFlight = this.drain().finally(() => {
      this.inFlight = null;
      if (this.dirty) {
        this.enqueue();
      }
    });
  }

  async flush(): Promise<void> {
    while (this.inFlight) {
      await this.inFlight;
    }
  }

  private async drain(): Promise<void> {
    while (this.dirty) {
      this.dirty = false;
      const content = this.serialize();
      try {
        if (!this.dirReady) {
          await fs.promises.mkdir(path.dirname(this.filePath), { recursive: true, mode: 0o700 });
          this.dirReady = true;
        }
        const tmpPath = `${this.filePath}.${process.pid}.${crypto.randomBytes(4).toString('hex')}.tmp`;
        try {
          await fs.promises.writeFile(tmpPath, content, { encoding: 'utf8', mode: 0o600 });
          await fs.promises.rename(tmpPath, this.filePath);
        } catch {
          await fs.promises.rm(tmpPath, { force: true }).catch(() => {});
          await fs.promises.writeFile(this.filePath, content, { encoding: 'utf8', mode: 0o600 });
        }
      } catch (err) {
        // 落盘失败不阻塞实时拍板主链路，但通过回调暴露排查告警
        this.onError?.(this.filePath, err);
      }
    }
  }
}
