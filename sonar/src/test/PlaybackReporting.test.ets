import { describe, expect, it, MockKit } from '@ohos/hypium';
import { SubsonicClient } from '../main/ets/sonar/api/SubsonicClient';
import { Song } from '../main/ets/sonar/api/SubsonicTypes';
import { AuthStore, SavedAuth } from '../main/ets/sonar/auth/AuthStore';
import { NetworkType } from '../main/ets/sonar/common/NetworkStatus';
import { EndpointRouter } from '../main/ets/sonar/network/routing/EndpointRouter';
import { PlaybackReporting } from '../main/ets/sonar/playback/PlaybackReporting';
import { RecentPlayHistoryStore } from '../main/ets/sonar/settings/RecentPlayHistoryStore';

export default function playbackReportingTest(): void {
  describe('PlaybackReporting', () => {
    it('reports local playback when connected and saves listening history while disconnected', 0, async () => {
      const mocks: MockKit = new MockKit();
      const auth: SavedAuth = {
        serverIdentity: 'https://example.test', serverUrls: ['https://example.test'],
      activeEndpoint: 'https://example.test', username: 'test', salt: 'test', token: 'test'
      };
      const song: Song = {
        id: 'downloaded-track', parent: '', isDir: false, title: 'Downloaded track',
        album: '', artist: '', size: 0, duration: 120
      };
      const store: AuthStore = AuthStore.getInstance();
      const client: SubsonicClient = SubsonicClient.getInstance();
      const history: RecentPlayHistoryStore = RecentPlayHistoryStore.getInstance();
      const reporting: PlaybackReporting = new PlaybackReporting(auth);
      const nowPlaying: number[] = [];
      const submissions: number[] = [];
      const historyTimes: number[] = [];
      let network: NetworkType = 'wifi';

      try {
        mocks.mockProperty(store, 'getCredentials', (): SavedAuth => auth);
        mocks.mockProperty(EndpointRouter, 'getNetworkType', (): NetworkType => network);
        mocks.mockProperty(client, 'reportNowPlaying', (id: string, positionMs: number): Promise<void> => {
          expect(id).assertEqual(song.id);
          nowPlaying.push(positionMs);
          return Promise.resolve();
        });
        mocks.mockProperty(client, 'submitScrobble', (id: string, playedAt: number): Promise<void> => {
          expect(id).assertEqual(song.id);
          submissions.push(playedAt);
          return Promise.resolve();
        });
        mocks.mockProperty(history, 'recordPlay', (_song: Song, playedAt: number): Promise<void> => {
          historyTimes.push(playedAt);
          return Promise.resolve();
        });

        reporting.bindSong(song);
        reporting.onPlaying((): number => 1000);
        expect(nowPlaying.join(',')).assertEqual('1000');
        reporting.onPositionChanged(60000);
        await reporting.complete(120000);
        expect(submissions.length).assertEqual(0);

        network = 'none';
        reporting.nowPlaying(61000);
        reporting.onPositionChanged(61000);
        await reporting.complete(120000);
        await reporting.waitForHistory();
        expect(nowPlaying.length).assertEqual(1);
        expect(submissions.length).assertEqual(0);
        expect(historyTimes.length).assertEqual(1);

        network = 'wifi';
        reporting.nowPlaying(62000);
        await reporting.complete(120000);
        await reporting.complete(120000);
        await reporting.waitForHistory();
        expect(nowPlaying.join(',')).assertEqual('1000,62000');
        expect(submissions.length).assertEqual(1);
        expect(submissions[0]).assertEqual(historyTimes[0]);
        expect(historyTimes.length).assertEqual(1);
      } finally {
        reporting.clear();
        mocks.clear(history);
        mocks.clear(client);
        mocks.clear(EndpointRouter);
        mocks.clear(store);
      }
    });
  });
}
