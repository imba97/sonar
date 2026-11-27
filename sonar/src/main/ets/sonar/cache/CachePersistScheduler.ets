const PERSIST_DEBOUNCE_MS: number = 5000;

/** 合并音乐和封面索引的写入，按版本确认哪些变更已保存。 */
export class CachePersistScheduler {
  private readonly writeIndex: () => Promise<boolean>;
  private revision: number = 0;
  private savedRevision: number = 0;
  private timerId: number = -1;
  private inFlight: Promise<boolean> | null = null;
  private retryAvailable: boolean = true;
  private closed: boolean = false;

  constructor(writeIndex: () => Promise<boolean>) {
    this.writeIndex = writeIndex;
  }

  markDirty(): void {
    this.revision++;
    this.retryAvailable = true;
  }

  schedulePersist(): void {
    if (this.closed || this.timerId >= 0 || this.savedRevision === this.revision) {
      return;
    }
    this.timerId = setTimeout((): void => {
      this.timerId = -1;
      void this.flush();
    }, PERSIST_DEBOUNCE_MS);
  }

  async flush(): Promise<void> {
    this.clearTimer();
    const requiredRevision: number = this.revision;
    while (this.savedRevision < requiredRevision) {
      if (this.inFlight === null) {
        this.inFlight = Promise.resolve().then(() => this.writeLatest());
      }
      if (!await this.inFlight) {
        return;
      }
    }
  }

  async close(): Promise<void> {
    this.closed = true;
    this.clearTimer();
    await this.inFlight;
    await this.flush();
  }

  private clearTimer(): void {
    if (this.timerId >= 0) {
      clearTimeout(this.timerId);
      this.timerId = -1;
    }
  }

  private async writeLatest(): Promise<boolean> {
    const revision: number = this.revision;
    try {
      if (await this.writeIndex()) {
        this.savedRevision = revision;
        this.retryAvailable = true;
        return true;
      }
      if (this.retryAvailable) {
        this.retryAvailable = false;
        this.schedulePersist();
      }
      return false;
    } finally {
      this.inFlight = null;
    }
  }
}
