import { Song } from '../api/SubsonicTypes';
import { AuthStore, SavedAuth } from '../auth/AuthStore';
import { SubsonicApi } from '../network/api/SubsonicApi';
import { SubsonicResponseParser } from '../network/api/SubsonicResponseParser';
import { CancelToken } from '../network/transport/CancelToken';

const MAX_ENTRIES: number = 400;
const FETCH_CONCURRENCY: number = 6;

/** 歌曲元数据唯一内存缓存；miss 时经 Subsonic getSong 回源。 */
export class SongMetadataCache {
  /** Map 插入序即 LRU 序：touch 为 delete 后重插末尾 */
  private static readonly cache: Map<string, Song> = new Map<string, Song>();
  private static owner: SavedAuth | null = null;

  static put(song: Song, auth: SavedAuth): void {
    if (song.id.length === 0 || auth !== AuthStore.getInstance().getCredentials()) {
      return;
    }
    SongMetadataCache.useAccount(auth);
    SongMetadataCache.touch(song.id, song);
    SongMetadataCache.evictIfNeeded();
  }

  private static async get(songId: string, cancelToken?: CancelToken): Promise<Song | null> {
    const auth: SavedAuth | null = AuthStore.getInstance().getCredentials();
    if (songId.length === 0 || auth === null || cancelToken?.isCancelled) {
      return null;
    }
    SongMetadataCache.useAccount(auth);
    const cached: Song | undefined = SongMetadataCache.cache.get(songId);
    if (cached !== undefined) {
      SongMetadataCache.touch(songId, cached);
      return cached;
    }
    try {
      const song: Song = await SubsonicApi.getSong(songId, cancelToken);
      if (cancelToken?.isCancelled || auth !== AuthStore.getInstance().getCredentials()) {
        return null;
      }
      SongMetadataCache.put(song, auth);
      return song;
    } catch (err) {
      if (cancelToken?.isCancelled || auth !== AuthStore.getInstance().getCredentials() ||
        SubsonicResponseParser.isNotFound(err as Error)) {
        return null;
      }
      throw err as Error;
    }
  }

  static async getMany(songIds: string[], cancelToken?: CancelToken): Promise<Song[]> {
    const auth: SavedAuth | null = AuthStore.getInstance().getCredentials();
    if (auth === null || cancelToken?.isCancelled) {
      return [];
    }
    const result: Song[] = [];
    for (let start: number = 0; start < songIds.length; start += FETCH_CONCURRENCY) {
      const chunkEnd: number = Math.min(start + FETCH_CONCURRENCY, songIds.length);
      const chunkPromises: Promise<Song | null>[] = [];
      for (let i: number = start; i < chunkEnd; i++) {
        chunkPromises.push(SongMetadataCache.get(songIds[i], cancelToken));
      }
      let chunkResults: (Song | null)[];
      try {
        chunkResults = await Promise.all(chunkPromises);
      } catch (err) {
        cancelToken?.cancel();
        throw err as Error;
      }
      if (cancelToken?.isCancelled || auth !== AuthStore.getInstance().getCredentials()) {
        return [];
      }
      for (let i: number = 0; i < chunkResults.length; i++) {
        const song: Song | null = chunkResults[i];
        if (song !== null) {
          result.push(song);
        }
      }
    }
    return result;
  }

  static invalidate(songId: string): void {
    SongMetadataCache.cache.delete(songId);
  }

  static clear(): void {
    SongMetadataCache.cache.clear();
    SongMetadataCache.owner = null;
  }

  private static useAccount(auth: SavedAuth): void {
    if (SongMetadataCache.owner !== auth) {
      SongMetadataCache.cache.clear();
      SongMetadataCache.owner = auth;
    }
  }

  private static touch(songId: string, song: Song): void {
    SongMetadataCache.cache.delete(songId);
    SongMetadataCache.cache.set(songId, song);
  }

  private static evictIfNeeded(): void {
    while (SongMetadataCache.cache.size > MAX_ENTRIES) {
      const oldest: IteratorResult<string> = SongMetadataCache.cache.keys().next();
      if (oldest.done || oldest.value === undefined) {
        break;
      }
      SongMetadataCache.cache.delete(oldest.value);
    }
  }
}
