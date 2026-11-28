import { PlaylistSnapshot } from './PlaylistSnapshot';

const STORAGE_KEY: string = 'playlist';
export const PLAYLIST_COUNT_KEY: string = 'playlistCount';

export class PlaylistStore {
  static init(snapshot: PlaylistSnapshot = PlaylistSnapshot.empty()): void {
    PlaylistStore.publish(snapshot);
  }

  static get(): PlaylistSnapshot {
    const value: PlaylistSnapshot | undefined = AppStorage.get<PlaylistSnapshot>(STORAGE_KEY);
    if (value === undefined) {
      return PlaylistSnapshot.empty();
    }
    return value;
  }

  static publish(snapshot: PlaylistSnapshot): void {
    AppStorage.setOrCreate<PlaylistSnapshot>(STORAGE_KEY, snapshot);
    const count: number = snapshot.entries.length;
    if (AppStorage.get<number>(PLAYLIST_COUNT_KEY) !== count) {
      AppStorage.setOrCreate<number>(PLAYLIST_COUNT_KEY, count);
    }
  }
}
