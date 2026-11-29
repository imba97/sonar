import { Song, SubsonicApiError } from '../api/SubsonicTypes';
import { AuthStore } from '../auth/AuthStore';
import { SongMetadataCache } from '../cache/SongMetadataCache';
import { SubsonicResponseParser } from '../network/api/SubsonicResponseParser';
import { RecentPlayEntry } from '../settings/RecentPlayHistoryStore';
import { ViewRequest } from './ViewRequestGate';

const RECENT_PAGE_SIZE: number = 60;

export interface MusicListPage {
  songs: Song[];
  nextOffset: number;
  hasMore: boolean;
  retryRequired?: boolean;
}

export class MusicListSource {
  static async recentPage(entries: readonly RecentPlayEntry[], offset: number, request: ViewRequest): Promise<MusicListPage> {
    let nextOffset: number = offset;
    while (true) {
      request.requireActive();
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
      request.requireActive();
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

  static merge(current: Song[], additional: Song[]): Song[] {
    const seen: Set<string> = new Set<string>(current.map((song: Song): string => song.id));
    return current.concat(MusicListSource.unseenSongs(additional, seen));
  }

  private static unseenSongs(songs: Song[], seen: Set<string>): Song[] {
    return songs.filter((song: Song): boolean => {
      if (!seen.has(song.id)) {
        seen.add(song.id);
        return true;
      }
      return false;
    });
  }
}
