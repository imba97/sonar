const PROGRESS_STALL_MS: number = 1500;
const BUFFER_RECOVERY_MS: number = 12_000;

export interface StallTimer {
  schedule: (callback: () => void, delayMs: number) => number;
  cancel: (id: number) => void;
}

const SYSTEM_TIMER: StallTimer = {
  schedule: (callback: () => void, delayMs: number): number => setTimeout(callback, delayMs),
  cancel: (id: number): void => clearTimeout(id)
};

export class PlaybackStallWatchdog {
  private watching: boolean = false;
  private stalled: boolean = false;
  private timerId: number = -1;
  private readonly onStallChanged: (stalled: boolean) => void;
  private readonly onTimeout: () => void;
  private readonly timer: StallTimer;

  constructor(onStallChanged: (stalled: boolean) => void, onTimeout: () => void, timer: StallTimer = SYSTEM_TIMER) {
    this.onStallChanged = onStallChanged;
    this.onTimeout = onTimeout;
    this.timer = timer;
  }

  isBuffering(): boolean {
    return this.stalled;
  }

  start(waitingForData: boolean): void {
    if (!this.watching) {
      this.watching = true;
      this.stalled = waitingForData;
      this.arm();
    }
  }

  waitForData(): void {
    if (this.watching && !this.stalled) {
      this.stalled = true;
      this.arm();
      this.onStallChanged(true);
    }
  }

  advance(): void {
    if (!this.watching) {
      return;
    }
    const wasStalled: boolean = this.stalled;
    this.stalled = false;
    this.arm();
    if (wasStalled) {
      this.onStallChanged(false);
    }
  }

  stop(): void {
    this.watching = false;
    this.stalled = false;
    this.cancel();
  }

  private arm(): void {
    this.cancel();
    this.timerId = this.timer.schedule((): void => {
      this.timerId = -1;
      if (this.stalled) {
        this.stop();
        this.onTimeout();
      } else {
        this.waitForData();
      }
    }, this.stalled ? BUFFER_RECOVERY_MS : PROGRESS_STALL_MS);
  }

  private cancel(): void {
    if (this.timerId >= 0) {
      this.timer.cancel(this.timerId);
      this.timerId = -1;
    }
  }
}
