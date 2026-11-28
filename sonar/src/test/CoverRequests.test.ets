import { describe, expect, it } from '@ohos/hypium';
import { CoverRequests } from '../main/ets/sonar/playback/CoverRequests';
import { CancelToken } from '../main/ets/sonar/network/transport/CancelToken';

export default function coverRequestsTest(): void {
  describe('CoverRequests', () => {
    it('shares artwork arriving after the first load failed', 0, async (): Promise<void> => {
      const requests: CoverRequests<string> = new CoverRequests<string>();
      expect(await requests.run('artwork', (): boolean => true, (): Promise<string | null> => Promise.resolve(null)))
        .assertEqual(null);
      let resolveCover: (source: string) => void = (_source: string): void => {};
      const response: Promise<string> = new Promise((resolve) => { resolveCover = resolve; });
      let downloads: number = 0;
      const fetch = (_token: CancelToken): Promise<string> => {
        downloads++;
        return response;
      };
      const list: Promise<string | null> = requests.run('artwork', (): boolean => true, fetch);
      const player: Promise<string | null> = requests.run('artwork', (): boolean => true, fetch);
      resolveCover('shared cover');
      expect(await list).assertEqual('shared cover');
      expect(await player).assertEqual('shared cover');
      expect(downloads).assertEqual(1);
    });
  });
}
