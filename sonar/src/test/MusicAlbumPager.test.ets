import { describe, expect, it } from '@ohos/hypium';
import { Album, Song } from '../main/ets/sonar/api/SubsonicTypes';
import { MusicAlbumPageSource, MusicAlbumPager } from '../main/ets/sonar/viewmodel/MusicAlbumPager';
import { ViewRequest } from '../main/ets/sonar/viewmodel/ViewRequestGate';

function song(id: string): Song {
  return { id, title: id, parent: '', album: '', artist: '', isDir: false, duration: 1, size: 1 };
}

export default function musicAlbumPagerTest(): void {
  describe('MusicAlbumPager', () => {
    it('shows ready albums and retries only the missing album in source order', 0, async (): Promise<void> => {
      const albums: Album[] = [
        { id: 'slow', artist: 'artist', artistId: 'artist' },
        { id: 'ready', artist: 'artist', artistId: 'artist' }
      ];
      let rejectSlow: (error: Error) => void = (_error: Error): void => {};
      const slow: Promise<Song[]> = new Promise((_resolve, reject) => { rejectSlow = reject; });
      let slowCalls: number = 0;
      let readyCalls: number = 0;
      const source: MusicAlbumPageSource = {
        list: (): Promise<Album[]> => Promise.resolve(albums),
        tracks: (album: Album): Promise<Song[]> => {
          if (album.id === 'slow') {
            return ++slowCalls === 1 ? slow : Promise.resolve([song('first')]);
          }
          readyCalls++;
          return Promise.resolve([song('second')]);
        }
      };
      const pager: MusicAlbumPager = new MusicAlbumPager(source);
      let notify: (songs: Song[]) => void = (_songs: Song[]): void => {};
      const published: Promise<Song[]> = new Promise((resolve) => { notify = resolve; });
      const attempt: Promise<boolean> = pager.next('newest', new ViewRequest(), notify)
        .then((): boolean => true, (): boolean => false);
      const partial: Song[] = await published;
      expect(partial.map((item: Song): string => item.id).join(',')).assertEqual('second');
      rejectSlow(new Error('temporarily unavailable'));
      expect(await attempt).assertFalse();

      const retry = await pager.next('newest', new ViewRequest(), (_songs: Song[]): void => {});
      expect(retry.items.map((item: Song): string => item.id).join(',')).assertEqual('first,second');
      expect(readyCalls).assertEqual(1);
      expect(slowCalls).assertEqual(2);
    });
  });
}
