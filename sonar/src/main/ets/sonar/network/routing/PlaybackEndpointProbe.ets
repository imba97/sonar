import { CancelToken } from '../transport/CancelToken';

const TRACK_END_WINDOW_MS: number = 10_000;
const MIN_PROBE_INTERVAL_MS: number = 60_000;

export class PlaybackEndpointProbe {
  private readonly results: Map<string, number> = new Map();
  private readonly failed: Set<string> = new Set();
  private token: CancelToken | null = null;
  private lastProbeStartedAt: number = -Infinity;
  private measuredForTrack: boolean = false;

  measure(addresses: string[], remainingMs: number, now: number,
    ping: (url: string, token: CancelToken) => Promise<number>): void {
    if (addresses.length < 2 || remainingMs <= 0 || remainingMs > TRACK_END_WINDOW_MS ||
      this.measuredForTrack || now - this.lastProbeStartedAt < MIN_PROBE_INTERVAL_MS) {
      return;
    }
    this.measuredForTrack = true;
    this.lastProbeStartedAt = now;
    const token: CancelToken = new CancelToken();
    this.token = token;
    for (const url of addresses) {
      void ping(url, token).then((latency: number): void => {
        if (this.token === token && !this.failed.has(url)) {
          this.results.set(url, latency);
        }
      }, (): void => {});
    }
  }

  beginTrack(current: string): string | undefined {
    let fastest: string | undefined;
    let best: number = Infinity;
    this.results.forEach((latency: number, url: string): void => {
      if (latency < best || (latency === best && url === current)) {
        fastest = url;
        best = latency;
      }
    });
    this.cancel();
    this.measuredForTrack = false;
    return fastest;
  }

  exclude(url: string): void {
    if (this.token !== null) {
      this.failed.add(url);
      this.results.delete(url);
    }
  }

  onImmediateProbe(now: number): void {
    this.cancel();
    this.lastProbeStartedAt = now;
  }

  reset(): void {
    this.cancel();
    this.measuredForTrack = false;
    this.lastProbeStartedAt = -Infinity;
  }

  cancel(): void {
    const previous: CancelToken | null = this.token;
    this.token = null;
    previous?.cancel();
    this.results.clear();
    this.failed.clear();
  }
}
