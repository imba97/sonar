const REQUIRED_SUCCESSES: number = 2;

/** Only consecutive authenticated probe successes can promote the local endpoint. */
export class LanProbeQualification {
  private successes: number = 0;

  recordSuccess(): boolean {
    this.successes++;
    return this.successes >= REQUIRED_SUCCESSES;
  }

  recordFailure(): void {
    this.successes = 0;
  }
}
