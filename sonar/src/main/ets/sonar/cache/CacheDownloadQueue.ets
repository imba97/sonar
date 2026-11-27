import { Logger } from '../common/Logger';

/** Set 去重 + FIFO 下载队列，默认并发数为 1 */
export class CacheDownloadQueue {
  private readonly pending: Set<string> = new Set<string>();
  private readonly queue: string[] = [];
  private readonly concurrency: number;
  private processing: Promise<void> | null = null;

  constructor(concurrency: number = 1) {
    this.concurrency = concurrency > 1 ? Math.floor(concurrency) : 1;
  }

  contains(id: string): boolean {
    return this.pending.has(id);
  }

  enqueue(id: string): boolean {
    if (id.length === 0 || this.pending.has(id)) {
      return false;
    }
    this.pending.add(id);
    this.queue.push(id);
    return true;
  }

  remove(id: string): void {
    if (!this.pending.has(id)) {
      return;
    }
    this.pending.delete(id);
    const idx: number = this.queue.indexOf(id);
    if (idx >= 0) {
      this.queue.splice(idx, 1);
    }
  }

  async clear(): Promise<void> {
    this.pending.clear();
    this.queue.length = 0;
    await this.processing;
  }

  process(handler: (id: string) => Promise<void>): Promise<void> {
    if (this.processing === null) {
      this.processing = Promise.resolve().then(() => this.drain(handler));
    }
    return this.processing;
  }

  private async drain(handler: (id: string) => Promise<void>): Promise<void> {
    try {
      while (this.queue.length > 0) {
        const workers: Promise<void>[] = [];
        const count: number = Math.min(this.queue.length, this.concurrency);
        for (let index: number = 0; index < count; index++) {
          workers.push(this.runWorker(handler));
        }
        await Promise.all(workers);
      }
    } finally {
      this.processing = null;
    }
  }

  private async runWorker(handler: (id: string) => Promise<void>): Promise<void> {
    while (this.queue.length > 0) {
      const id: string | undefined = this.queue.shift();
      if (id === undefined) {
        return;
      }
      this.pending.delete(id);
      try {
        await handler(id);
      } catch (err) {
        Logger.warn('CacheDownloadQueue', `handler failed id=${id}: ${(err as Error).message}`);
      }
    }
  }
}
