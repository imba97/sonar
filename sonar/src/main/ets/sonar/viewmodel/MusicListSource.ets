import { Album, MusicListKind, Song, SubsonicApiError } from '../api/SubsonicTypes';
import { AuthStore } from '../auth/AuthStore';
import { SongMetadataCache } from '../cache/SongMetadataCache';
import { SubsonicApi } from '../network/api/SubsonicApi';
import { SubsonicResponseParser } from '../network/api/SubsonicResponseParser';
import { RecentPlayEntry } from '../settings/RecentPlayHistoryStore';
import { ViewRequest } from './ViewRequestGate';

const RECENT_PAGE_SIZE: number = 60;
const ALBUM_BATCH_SIZE: number = 12;
const ALBUM_DETAIL_CONCURRENCY: number = 4;

export interface MusicListPage {
  songs: Song[];
  nextOffset: number;
  hasMore: boolean;
  retryRequired?: boolean;
}

export class MusicListSource {
  static async albumPage(kind: MusicListKind, offset: number, request: ViewRequest): Promise<MusicListPage> {
    const type: string = kind === 'frequent' ? 'frequent' : 'newest';
    const seen: Set<string> = new Set<string>();
    let nextOffset: number = offset;
    while (true) {
      MusicListSource.requireCurrent(request);
      const response = await SubsonicApi.getAlbumList2(type, ALBUM_BATCH_SIZE, nextOffset, request.token);
      MusicListSource.requireCurrent(request);
      const albums: Album[] = response.albumList2.album ?? [];
      const pending: Album[] = albums.filter((album: Album): boolean => {
        const isNew: boolean = !seen.has(album.id);
        seen.add(album.id);
        return isNew;
      });
      nextOffset += albums.length;
      const hasMore: boolean = albums.length >= ALBUM_BATCH_SIZE && pending.length > 0;
      const songs: Song[] = MusicListSource.merge([], await MusicListSource.loadAlbums(pending, request));
      if (songs.length > 0 || !hasMore) {
        if (kind === 'frequent') {
          songs.sort((left: Song, right: Song): number => (right.playCount ?? 0) - (left.playCount ?? 0));
        }
        return { songs: songs, nextOffset: nextOffset, hasMore: hasMore };
      }
    }
  }

  static async recentPage(entries: readonly RecentPlayEntry[], offset: number, request: ViewRequest): Promise<MusicListPage> {
    let nextOffset: number = offset;
    while (true) {
      MusicListSource.requireCurrent(request);
      const page: RecentPlayEntry[] = entries.slice(nextOffset, nextOffset + RECENT_PAGE_SIZE);
      const missingIds: string[] = page.filter((entry: RecentPlayEntry): boolean => entry.song === undefined)
        .map((entry: RecentPlayEntry): string => entry.songId);
      let fetched: Song[];
      try {
        fetched = await SongMetadataCache.getMany(missingIds, request.token);
      } catch (err) {
        if (request.auth !== AuthStore.getInstance().getCredentials() || !(err instanceof SubsonicApiError) ||
          !SubsonicResponseParser.isRetryableError(err)) {
          throw err as Error;
        }
        const saved: Song[] = MusicListSource.resolveRecentEntries(entries.slice(offset), []);
        if (saved.length === 0) {
          throw err as Error;
        }
        return { songs: saved, nextOffset: offset, hasMore: true, retryRequired: true };
      }
      MusicListSource.requireCurrent(request);
      const songs: Song[] = MusicListSource.resolveRecentEntries(page, fetched);
      nextOffset += page.length;
      const hasMore: boolean = nextOffset < entries.length;
      if (songs.length > 0 || !hasMore) {
        return { songs: songs, nextOffset: nextOffset, hasMore: hasMore };
      }
    }
  }

  private static resolveRecentEntries(entries: RecentPlayEntry[], fetched: Song[]): Song[] {
    const songById: Map<string, Song> = new Map<string, Song>();
    for (const song of fetched) {
      songById.set(song.id, song);
    }
    const songs: Song[] = [];
    for (const entry of entries) {
      const song: Song | undefined = entry.song ?? songById.get(entry.songId);
      if (song !== undefined) {
        songs.push(song);
      }
    }
    return songs;
  }

  private static async loadAlbums(albums: Album[], request: ViewRequest): Promise<Song[]> {
    let next: number = 0;
    let stopped: boolean = false;
    const songLists: Song[][] = [];
    const worker = async (): Promise<void> => {
      try {
        while (!stopped && next < albums.length) {
          MusicListSource.requireCurrent(request);
          const index: number = next++;
          songLists[index] = await MusicListSource.loadAlbumSongs(albums[index], request);
        }
      } catch (err) {
        stopped = true;
        throw err as Error;
      }
    };
    const workers: Promise<void>[] = [];
    const count: number = Math.min(ALBUM_DETAIL_CONCURRENCY, albums.length);
    for (let index: number = 0; index < count; index++) {
      workers.push(worker());
    }
    try {
      await Promise.all(workers);
      MusicListSource.requireCurrent(request);
    } catch (err) {
      request.token.cancel();
      throw err as Error;
    }
    return songLists.flat();
  }

  private static async loadAlbumSongs(album: Album, request: ViewRequest): Promise<Song[]> {
    try {
      const detail = await SubsonicApi.getAlbum(album.id, request.token);
      const songs: Song[] = detail.album.song ?? [];
      const cover: string = album.coverArt ?? detail.album.coverArt ?? '';
      for (const song of songs) {
        if (!song.coverArt && cover.length > 0) {
          song.coverArt = cover;
        }
      }
      return songs;
    } catch (err) {
      if (SubsonicResponseParser.isNotFound(err as Error)) {
        return [];
      }
      throw err as Error;
    }
  }

  static merge(current: Song[], additional: Song[]): Song[] {
    const merged: Song[] = current.slice();
    const seen: Set<string> = new Set<string>(current.map((song: Song): string => song.id));
    for (const song of additional) {
      if (!seen.has(song.id)) {
        seen.add(song.id);
        merged.push(song);
      }
    }
    return merged;
  }

  private static requireCurrent(request: ViewRequest): void {
    if (request.token.isCancelled || request.auth !== AuthStore.getInstance().getCredentials()) {
      throw new Error('Request cancelled');
    }
  }
}
