interface DeferredWriteResult {
  revision: number;
  written: boolean;
}

/** 串行保存最新状态，按版本确认哪些变更已写入。 */
export class DeferredWrites {
  private readonly write: () => Promise<boolean>;
  private readonly delayMs: number;
  private revision: number = 0;
  private savedRevision: number = 0;
  private timerId: number = -1;
  private inFlight: Promise<DeferredWriteResult> | null = null;
  private retryRevision: number = -1;
  private closed: boolean = false;

  constructor(write: () => Promise<boolean>, delayMs: number) {
    this.write = write;
    this.delayMs = delayMs;
  }

  markDirty(): void {
    this.revision++;
  }

  schedulePersist(debounce: boolean = false): void {
    if (debounce) {
      this.clearTimer();
    }
    if (this.closed || this.timerId >= 0 || this.savedRevision === this.revision) {
      return;
    }
    this.timerId = setTimeout((): void => {
      this.timerId = -1;
      void this.flush();
    }, this.delayMs);
  }

  async flush(): Promise<void> {
    this.clearTimer();
    await this.flushThrough(this.revision, false);
  }

  private async flushThrough(requiredRevision: number, closing: boolean): Promise<boolean> {
    while (this.savedRevision < requiredRevision && (!this.closed || closing)) {
      if (this.inFlight === null) {
        this.inFlight = Promise.resolve().then(() => this.writeLatest());
      }
      const result: DeferredWriteResult = await this.inFlight;
      if (!result.written && result.revision >= requiredRevision) {
        return false;
      }
    }
    return true;
  }

  async close(keepPending: boolean = true): Promise<void> {
    this.closed = true;
    this.clearTimer();
    await this.inFlight;
    if (keepPending && !await this.flushThrough(this.revision, true)) {
      await this.flushThrough(this.revision, true);
    }
  }

  private clearTimer(): void {
    if (this.timerId >= 0) {
      clearTimeout(this.timerId);
      this.timerId = -1;
    }
  }

  private async writeLatest(): Promise<DeferredWriteResult> {
    const revision: number = this.revision;
    try {
      if (await this.write()) {
        this.savedRevision = revision;
        return { revision, written: true };
      }
      if (this.retryRevision !== revision) {
        this.retryRevision = revision;
        this.schedulePersist();
      }
      return { revision, written: false };
    } finally {
      this.inFlight = null;
    }
  }
}
