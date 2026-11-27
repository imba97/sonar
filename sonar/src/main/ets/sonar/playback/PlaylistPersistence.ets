import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { Song } from '../api/SubsonicTypes';
import { Logger } from '../common/Logger';
import { PlaylistEntry } from './PlaylistSnapshot';

const STORE_NAME: string = 'sonar_playlist';
const SAVE_DELAY_MS: number = 400;

export interface StoredPlaylist {
  songs: Song[];
  currentIndex: number;
  albumCoverArtId: string;
}

interface PendingPlaylist {
  entries: PlaylistEntry[];
  currentIndex: number;
  albumCoverArtId: string;
}

export class PlaylistPersistence {
  private readonly context: common.UIAbilityContext;
  private readonly key: string;
  private store: Promise<preferences.Preferences> | null = null;
  private latest: PendingPlaylist | null = null;
  private queued: PendingPlaylist | null = null;
  private saved: PendingPlaylist | null = null;
  private timer: number = -1;
  private writes: Promise<void> = Promise.resolve();
  private closed: boolean = false;

  constructor(context: common.UIAbilityContext, accountKey: string) {
    this.context = context;
    this.key = `queue_${accountKey}`;
  }

  async load(): Promise<StoredPlaylist | null> {
    try {
      const store: preferences.Preferences = await this.open();
      const value: preferences.ValueType = await store.get(this.key, '');
      if (typeof value !== 'string' || value.length === 0) {
        return null;
      }
      const stored: StoredPlaylist = JSON.parse(value) as StoredPlaylist;
      if (!Array.isArray(stored.songs)) {
        return null;
      }
      const songs: Song[] = [];
      let currentIndex: number = -1;
      for (let index: number = 0; index < stored.songs.length; index++) {
        const song: Song = stored.songs[index];
        if (!song || typeof song.id !== 'string' || song.id.length === 0 || typeof song.title !== 'string') {
          continue;
        }
        if (index === stored.currentIndex) {
          currentIndex = songs.length;
        }
        songs.push(song);
      }
      const albumCoverArtId: string = typeof stored.albumCoverArtId === 'string' ? stored.albumCoverArtId : '';
      return { songs, currentIndex, albumCoverArtId };
    } catch (err) {
      Logger.warn('PlaylistPersistence', `load failed: ${(err as Error).message}`);
      return null;
    }
  }

  scheduleSave(entries: PlaylistEntry[], currentIndex: number, albumCoverArtId: string): void {
    if (this.closed) {
      return;
    }
    // Queue mutations replace the array, so this retains a consistent snapshot for the debounce.
    this.latest = { entries, currentIndex, albumCoverArtId };
    this.cancelTimer();
    this.timer = setTimeout((): void => {
      void this.flushPending();
    }, SAVE_DELAY_MS);
  }

  flushPending(): Promise<void> {
    this.cancelTimer();
    const snapshot: PendingPlaylist | null = this.latest;
    return this.closed || snapshot === null || snapshot === this.queued || snapshot === this.saved ?
      this.writes : this.save(snapshot);
  }

  async close(keepPlaylist: boolean): Promise<void> {
    if (this.closed) {
      await this.writes;
      return;
    }
    this.closed = true;
    this.cancelTimer();
    await this.writes;
    if (keepPlaylist) {
      if (this.latest !== null && this.latest !== this.saved) {
        await this.save(this.latest);
      }
      return;
    }
    this.latest = null;
    await this.enqueue(async (store: preferences.Preferences): Promise<void> => {
      await store.delete(this.key);
      await store.flush();
    });
  }

  private save(snapshot: PendingPlaylist): Promise<void> {
    this.queued = snapshot;
    return this.enqueue(async (store: preferences.Preferences): Promise<void> => {
      const stored: StoredPlaylist = {
        songs: snapshot.entries.map((entry: PlaylistEntry): Song => entry.song),
        currentIndex: snapshot.currentIndex,
        albumCoverArtId: snapshot.albumCoverArtId
      };
      await store.put(this.key, JSON.stringify(stored));
      await store.flush();
      this.saved = snapshot;
    }).finally((): void => {
      if (this.queued === snapshot) {
        this.queued = null;
      }
    });
  }

  private open(): Promise<preferences.Preferences> {
    if (this.store === null) {
      this.store = preferences.getPreferences(this.context, { name: STORE_NAME }).catch((err: Error) => {
        this.store = null;
        throw err;
      });
    }
    return this.store;
  }

  private cancelTimer(): void {
    if (this.timer >= 0) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }

  private enqueue(work: (store: preferences.Preferences) => Promise<void>): Promise<void> {
    this.writes = this.writes.then(async (): Promise<void> => {
      await work(await this.open());
    }).catch((err: Error): void => {
      Logger.warn('PlaylistPersistence', `write failed: ${err.message}`);
    });
    return this.writes;
  }
}
