import { describe, expect, it } from '@ohos/hypium';
import { SavedAuth } from '../main/ets/sonar/auth/AuthStore';
import { ScrobbleRequests } from '../main/ets/sonar/network/api/ScrobbleRequests';

function account(username: string): SavedAuth {
  return {
    serverIdentity: 'https://example.test', serverUrls: ['https://example.test'],
      activeEndpoint: 'https://example.test', username, salt: 'test', token: 'test'
  };
}

export default function scrobbleRequestsTest(): void {
  describe('ScrobbleRequests', () => {
    it('keeps the current account request after the previous account finishes', 0, async () => {
      const requests: ScrobbleRequests = new ScrobbleRequests();
      let finishPrevious: () => void = (): void => {};
      const old = requests.share(account('previous'), 'submission:song', () =>
        new Promise<void>((resolve) => { finishPrevious = resolve; }));
      requests.clear();
      const current: SavedAuth = account('current');
      let finishCurrent: () => void = (): void => {};
      const next = requests.share(current, 'submission:song', () =>
        new Promise<void>((resolve) => { finishCurrent = resolve; }));
      finishPrevious();
      await old;

      const duplicate = requests.share(current, 'submission:song', () => Promise.resolve());
      expect(duplicate === next).assertTrue();
      finishCurrent();
      await next;
      const following = requests.share(current, 'submission:song', () => Promise.resolve());
      expect(following === next).assertFalse();
      await following;
    });
  });
}
