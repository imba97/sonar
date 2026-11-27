import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { Song } from '../api/SubsonicTypes';
import { Logger } from '../common/Logger';
import { PlaylistEntry } from './PlaylistSnapshot';
import { PlaybackMode } from './PlaybackSnapshot';

const STORE_NAME: string = 'sonar_playlist';
const SAVE_DELAY_MS: number = 400;

interface StoredPlaylistNavigation {
  currentIndex: number;
  positionMs: number;
  mode: PlaybackMode;
  shuffleOrder: number[];
}

export interface StoredPlaylist extends StoredPlaylistNavigation {
  songs: Song[];
  fallbackCoverArtIds: string[];
  playNextIndices: number[];
}

interface PendingPlaylist extends StoredPlaylistNavigation {
  entries: PlaylistEntry[];
  playNextIds: number[];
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
      const fallbackCoverArtIds: string[] = [];
      const storedCovers: string[] = Array.isArray(stored.fallbackCoverArtIds) ? stored.fallbackCoverArtIds : [];
      const indexMap: Map<number, number> = new Map<number, number>();
      for (let index: number = 0; index < stored.songs.length; index++) {
        const song: Song = stored.songs[index];
        if (!song || typeof song.id !== 'string' || song.id.length === 0 || typeof song.title !== 'string') {
          continue;
        }
        indexMap.set(index, songs.length);
        songs.push(song);
        const cover: string | undefined = storedCovers[index];
        fallbackCoverArtIds.push(typeof cover === 'string' ? cover : '');
      }
      const currentIndex: number = indexMap.get(stored.currentIndex) ?? -1;
      const mode: PlaybackMode = stored.mode === 'random' || stored.mode === 'singleLoop' ? stored.mode : 'listLoop';
      const shuffleOrder: number[] = mode === 'random' ? this.remapIndices(stored.shuffleOrder, indexMap) : [];
      const playNextIndices: number[] = this.remapIndices(stored.playNextIndices, indexMap, currentIndex);
      return {
        songs, fallbackCoverArtIds, currentIndex, mode, playNextIndices,
        positionMs: this.restorePosition(stored.positionMs, songs[currentIndex]),
        shuffleOrder: shuffleOrder.length === songs.length ? shuffleOrder : []
      };
    } catch (err) {
      Logger.warn('PlaylistPersistence', `load failed: ${(err as Error).message}`);
      return null;
    }
  }

  scheduleSave(snapshot: PendingPlaylist): void {
    if (this.closed) {
      return;
    }
    // Queue mutations replace the arrays, so the debounce retains a consistent snapshot.
    this.latest = snapshot;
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
        fallbackCoverArtIds: snapshot.entries.map((entry: PlaylistEntry): string => entry.fallbackCoverArtId),
        currentIndex: snapshot.currentIndex,
        positionMs: snapshot.positionMs,
        mode: snapshot.mode,
        shuffleOrder: snapshot.shuffleOrder,
        playNextIndices: this.resolvePlayNextIndices(snapshot)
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

  private restorePosition(positionMs: number, song: Song | undefined): number {
    if (song === undefined || !Number.isFinite(positionMs) || positionMs <= 0) {
      return 0;
    }
    return song.duration > 0 && positionMs >= song.duration * 1000 ? 0 : Math.floor(positionMs);
  }

  private resolvePlayNextIndices(snapshot: PendingPlaylist): number[] {
    if (snapshot.playNextIds.length === 0) {
      return [];
    }
    const indexMap: Map<number, number> = new Map<number, number>();
    snapshot.entries.forEach((entry: PlaylistEntry, index: number): void => { indexMap.set(entry.id, index); });
    return this.remapIndices(snapshot.playNextIds, indexMap);
  }

  private remapIndices(indices: number[], indexMap: Map<number, number>, skip: number = -1): number[] {
    if (!Array.isArray(indices)) {
      return [];
    }
    const seen: Set<number> = new Set<number>();
    for (const value of indices) {
      const index: number | undefined = indexMap.get(value);
      if (index !== undefined && index !== skip) {
        seen.add(index);
      }
    }
    return Array.from(seen);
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
