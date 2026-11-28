const FIRST_DELAY_MS: number = 10_000;
const MAX_DELAY_MS: number = 60_000;

export class LanFailoverCooldown {
  private nextDelayMs: number = FIRST_DELAY_MS;

  afterFailure(): number {
    const delay: number = this.nextDelayMs;
    this.nextDelayMs = Math.min(delay * 2, MAX_DELAY_MS);
    return delay;
  }

  reset(): void {
    this.nextDelayMs = FIRST_DELAY_MS;
  }
}
