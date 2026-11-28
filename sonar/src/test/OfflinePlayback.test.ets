import { describe, expect, it } from '@ohos/hypium';
import { SavedAuth } from '../main/ets/sonar/auth/AuthStore';
import { StreamResource } from '../main/ets/sonar/network/media/StreamResource';
import { PlayerSlot } from '../main/ets/sonar/playback/pipeline/PlayerSlot';

class OfflineTestResource extends StreamResource {
  isCurrent(): boolean { return true; }
}

export default function offlinePlaybackTest(): void {
  describe('OfflinePlayback', () => {
    it('fails locally when a selected offline file is missing', 0, async () => {
      const auth: SavedAuth = {
        serverIdentity: 'https://example.test', serverUrls: ['https://example.test'],
      activeEndpoint: 'https://example.test', username: 'test', salt: 'test', token: 'test'
      };
      const slot: PlayerSlot = new PlayerSlot();
      slot.streamResource = new OfflineTestResource('missing-offline-track', auth, true);
      let message: string = '';
      try {
        await slot.open(0, true);
      } catch (err) {
        message = (err as Error).message;
      } finally {
        await slot.release();
      }
      expect(message).assertEqual('Offline audio file is unavailable');
    });
  });
}
