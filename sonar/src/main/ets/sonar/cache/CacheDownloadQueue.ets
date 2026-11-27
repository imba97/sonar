import { Logger } from '../common/Logger';

interface DownloadDrain {
  handler: (id: string) => Promise<void>;
  completion: Promise<void>;
  finish: () => void;
}

/** 优先任务先出队，同一优先级按入队顺序分配名额。 */
export class CacheDownloadQueue {
  private readonly prioritized: Set<string> = new Set();
  private readonly pending: Set<string> = new Set();
  private readonly concurrency: number;
  private activeDrain: DownloadDrain | null = null;
  private running: number = 0;
  private pumpScheduled: boolean = false;

  constructor(concurrency: number = 1) {
    this.concurrency = concurrency > 1 ? Math.floor(concurrency) : 1;
  }

  enqueue(id: string, prioritize: boolean = false): boolean {
    if (id.length === 0 || this.prioritized.has(id)) {
      return false;
    }
    if (prioritize) {
      this.pending.delete(id);
      this.prioritized.add(id);
      return true;
    }
    if (this.pending.has(id)) {
      return false;
    }
    this.pending.add(id);
    return true;
  }

  remove(id: string): void {
    this.prioritized.delete(id);
    this.pending.delete(id);
  }

  async clear(): Promise<void> {
    this.prioritized.clear();
    this.pending.clear();
    await this.activeDrain?.completion;
  }

  process(handler: (id: string) => Promise<void>): Promise<void> {
    if (this.activeDrain === null) {
      let finish: () => void = (): void => {};
      const completion: Promise<void> = new Promise((resolve) => { finish = resolve; });
      this.activeDrain = { handler, completion, finish };
    }
    this.schedulePump();
    return this.activeDrain.completion;
  }

  private schedulePump(): void {
    if (!this.pumpScheduled) {
      this.pumpScheduled = true;
      void Promise.resolve().then((): void => {
        this.pumpScheduled = false;
        this.pump();
      });
    }
  }

  private pump(): void {
    const drain: DownloadDrain | null = this.activeDrain;
    if (drain === null) {
      return;
    }
    while (this.running < this.concurrency) {
      const prioritized: IteratorResult<string> = this.prioritized.values().next();
      const next: IteratorResult<string> = prioritized.done ? this.pending.values().next() : prioritized;
      if (next.done) {
        break;
      }
      const id: string = next.value;
      this.remove(id);
      this.running++;
      void this.run(id, drain);
    }
    if (this.running === 0) {
      this.activeDrain = null;
      drain.finish();
    }
  }

  private async run(id: string, drain: DownloadDrain): Promise<void> {
    try {
      await drain.handler(id);
    } catch (err) {
      Logger.warn('CacheDownloadQueue', `handler failed id=${id}: ${(err as Error).message}`);
    } finally {
      this.running--;
      this.schedulePump();
    }
  }
}
