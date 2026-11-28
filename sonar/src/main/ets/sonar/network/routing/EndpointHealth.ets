const MIN_SWITCH_GAIN_MS: number = 50;
const MIN_SWITCH_GAIN_RATIO: number = 0.25;
const UNMEASURED_LATENCY_MS: number = 10_000;

export class EndpointHealth {
  private readonly latency: Map<string, number> = new Map();

  clear(): void {
    this.latency.clear();
  }

  recordProbe(url: string, elapsedMs: number): void {
    const previous: number = this.score(url);
    this.latency.set(url, this.latency.has(url) && Number.isFinite(previous) ?
      (previous + elapsedMs) / 2 : elapsedMs);
  }

  recordFailure(url: string): void {
    this.latency.set(url, Infinity);
  }

  recordSuccess(url: string): void {
    if (this.isFailed(url)) {
      this.latency.delete(url);
    }
  }

  isFailed(url: string): boolean {
    return this.latency.get(url) === Infinity;
  }

  rank(urls: string[], active: string): string[] {
    return urls.slice().sort((left: string, right: string): number => {
      if (left === active && !this.isFailed(left)) {
        return -1;
      }
      if (right === active && !this.isFailed(right)) {
        return 1;
      }
      return this.score(left) - this.score(right);
    });
  }

  chooseMeasured(urls: string[], active: string): string {
    const fastest: string = this.rank(urls, '')[0] ?? active;
    const activeMs: number = this.score(active);
    const gain: number = activeMs - this.score(fastest);
    return gain >= Math.max(MIN_SWITCH_GAIN_MS, activeMs * MIN_SWITCH_GAIN_RATIO) ? fastest : active;
  }

  private score(url: string): number {
    return this.latency.get(url) ?? UNMEASURED_LATENCY_MS;
  }
}
