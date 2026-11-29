import { describe, expect, it } from '@ohos/hypium';
import { PlaybackEndpointProbe } from '../main/ets/sonar/network/routing/PlaybackEndpointProbe';
import { CancelToken } from '../main/ets/sonar/network/transport/CancelToken';

const PRIMARY: string = 'https://primary.example.test';
const BACKUP: string = 'https://backup.example.test';
const ADDRESSES: string[] = [PRIMARY, BACKUP];

export default function playbackEndpointProbeTest(): void {
  describe('PlaybackEndpointProbe', () => {
    it('measures only in the final ten seconds and collects one result per address before the next track', 0,
      async () => {
        const probe: PlaybackEndpointProbe = new PlaybackEndpointProbe();
        const calls: string[] = [];
        const ping = (url: string): Promise<number> => {
          calls.push(url);
          return Promise.resolve(url === PRIMARY ? 180 : 30);
        };
        probe.measure(ADDRESSES, 10001, 0, ping);
        probe.measure([PRIMARY], 10000, 0, ping);
        probe.measure(ADDRESSES, 0, 0, ping);
        expect(calls.length).assertEqual(0);
        probe.measure(ADDRESSES, 10000, 0, ping);
        probe.measure(ADDRESSES, 5000, 61000, ping);
        expect(calls.join(',')).assertEqual(ADDRESSES.join(','));
        await Promise.resolve();
        expect(probe.beginTrack(PRIMARY)).assertEqual(BACKUP);
        expect(probe.beginTrack(PRIMARY) === undefined).assertTrue();
      });

    it('requires sixty seconds between probes even across changes of track', 0, async () => {
      const probe: PlaybackEndpointProbe = new PlaybackEndpointProbe();
      let calls: number = 0;
      const ping = (_url: string): Promise<number> => {
        calls++;
        return Promise.resolve(50);
      };
      probe.onImmediateProbe(1000);
      probe.measure(ADDRESSES, 10000, 60999, ping);
      expect(calls).assertEqual(0);
      probe.measure(ADDRESSES, 5000, 61000, ping);
      await Promise.resolve();
      expect(probe.beginTrack(BACKUP)).assertEqual(BACKUP);
      probe.measure(ADDRESSES, 10000, 120999, ping);
      expect(calls).assertEqual(2);
      probe.measure(ADDRESSES, 9000, 121000, ping);
      expect(calls).assertEqual(4);
      probe.cancel();
    });

    it('starts the next track with available results and ignores late replies', 0, async () => {
      const probe: PlaybackEndpointProbe = new PlaybackEndpointProbe();
      let finishSlow: (latency: number) => void = (_latency: number): void => {};
      let cancelled: boolean = false;
      probe.measure(ADDRESSES, 10000, 1000, (url: string, token: CancelToken): Promise<number> => {
        if (url === BACKUP) {
          return Promise.resolve(60);
        }
        token.onCancel((): void => { cancelled = true; });
        return new Promise<number>((resolve): void => { finishSlow = resolve; });
      });
      await Promise.resolve();
      expect(probe.beginTrack(PRIMARY)).assertEqual(BACKUP);
      expect(cancelled).assertTrue();
      finishSlow(20);
      await Promise.resolve();
      expect(probe.beginTrack(BACKUP) === undefined).assertTrue();
    });

    it('discards candidates that fail a real request or belong to an old network', 0, async () => {
      const probe: PlaybackEndpointProbe = new PlaybackEndpointProbe();
      const ping = (url: string): Promise<number> => Promise.resolve(url === PRIMARY ? 180 : 30);
      probe.measure(ADDRESSES, 10000, 1000, ping);
      await Promise.resolve();
      probe.exclude(BACKUP);
      expect(probe.beginTrack(PRIMARY)).assertEqual(PRIMARY);
      probe.measure(ADDRESSES, 10000, 61000, ping);
      probe.onImmediateProbe(62000);
      await Promise.resolve();
      expect(probe.beginTrack(PRIMARY) === undefined).assertTrue();
    });
  });
}
