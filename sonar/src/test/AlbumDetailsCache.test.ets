import { describe, expect, it } from '@ohos/hypium';
import { AlbumDetailResponse } from '../main/ets/sonar/api/SubsonicTypes';
import { SavedAuth } from '../main/ets/sonar/auth/AuthStore';
import { AlbumDetailsCache } from '../main/ets/sonar/network/api/AlbumDetailsCache';
import { CancelToken } from '../main/ets/sonar/network/transport/CancelToken';

function account(username: string): SavedAuth {
  return {
    serverIdentity: 'https://example.test', serverUrls: ['https://example.test'],
      activeEndpoint: 'https://example.test', username, salt: 'test', token: 'test'
  };
}

function album(name: string): AlbumDetailResponse {
  return {
    status: 'ok', version: '1.16.1', type: 'fixture', serverVersion: '1', openSubsonic: true, album: {
      id: 'album', name, artist: '', artistId: '', songCount: 0, duration: 0, song: []
    }
  };
}

export default function albumDetailsCacheTest(): void {
  describe('AlbumDetailsCache', () => {
    it('reuses a fresh result within the same account and refreshes expired results', 0, async () => {
      let now: number = 0;
      const cache: AlbumDetailsCache = new AlbumDetailsCache((): number => now);
      const owner: SavedAuth = account('first');
      let requests: number = 0;
      const fetch = (): Promise<AlbumDetailResponse> => Promise.resolve(album(String(++requests)));

      expect((await cache.load(owner, 'album', undefined, fetch)).album.name).assertEqual('1');
      expect((await cache.load(owner, 'album', undefined, fetch)).album.name).assertEqual('1');
      now += 30_000;
      expect((await cache.load(owner, 'album', undefined, fetch)).album.name).assertEqual('2');
      expect((await cache.load(account('second'), 'album', undefined, fetch)).album.name).assertEqual('3');
    });

    it('does not cache a cancelled request or a completed request from a previous account', 0, async () => {
      const cache: AlbumDetailsCache = new AlbumDetailsCache();
      const owner: SavedAuth = account('first');
      const cancel: CancelToken = new CancelToken();
      let cancelled: boolean = false;
      try {
        await cache.load(owner, 'album', cancel, (): Promise<AlbumDetailResponse> => {
          cancel.cancel();
          return Promise.resolve(album('cancelled'));
        });
      } catch (_err) {
        cancelled = true;
      }
      expect(cancelled).assertTrue();

      let finishOld: (response: AlbumDetailResponse) => void = (_response: AlbumDetailResponse): void => {};
      const old = cache.load(owner, 'album', undefined, (): Promise<AlbumDetailResponse> =>
        new Promise<AlbumDetailResponse>((resolve) => { finishOld = resolve; }));
      const current: SavedAuth = account('second');
      await cache.load(current, 'album', undefined, () => Promise.resolve(album('current')));
      finishOld(album('old'));
      expect((await old).album.name).assertEqual('old');
      const recent: AlbumDetailResponse =
        await cache.load(current, 'album', undefined, () => Promise.resolve(album('unexpected')));
      expect(recent.album.name).assertEqual('current');
    });
  });
}
