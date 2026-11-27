const RETRY_BASE_DELAY_MS: number = 1500;
const MAX_RETRIES: number = 3;

export class PlaybackRecovery {
  active: boolean = false;
  positionMs: number = 0;
  private attempts: number = 0;
  private timer: number = -1;
  private generation: number = 0;

  begin(positionMs: number): void {
    this.clear();
    this.positionMs = positionMs;
    this.active = true;
  }

  schedule(retry: () => void): boolean {
    if (!this.active) {
      return false;
    }
    if (this.timer >= 0) {
      return true;
    }
    if (this.attempts >= MAX_RETRIES) {
      return false;
    }
    const generation: number = this.generation;
    const delay: number = ++this.attempts * RETRY_BASE_DELAY_MS;
    this.timer = setTimeout((): void => {
      if (generation === this.generation) {
        this.timer = -1;
        retry();
      }
    }, delay);
    return true;
  }

  clear(): void {
    this.generation++;
    this.active = false;
    this.attempts = 0;
    if (this.timer >= 0) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }
}
