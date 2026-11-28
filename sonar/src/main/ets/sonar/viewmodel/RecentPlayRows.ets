import { Song } from '../api/SubsonicTypes';
import { RecentPlayEntry } from '../settings/RecentPlayHistoryStore';
import { MusicListPage, MusicListSource } from './MusicListSource';

export interface RecentHistoryAfterRemoval {
  entries: readonly RecentPlayEntry[];
  offset: number;
  confirmedSongCount: number;
  rowIndex: number;
  reachedEnd: boolean;
}

export function recentHistoryAfterRemoval(entries: readonly RecentPlayEntry[], offset: number, songs: Song[],
  confirmedSongCount: number, songId: string): RecentHistoryAfterRemoval {
  const historyIndex: number = entries.findIndex((entry: RecentPlayEntry): boolean => entry.songId === songId);
  const remaining: readonly RecentPlayEntry[] =
    historyIndex < 0 ? entries : entries.filter((entry: RecentPlayEntry): boolean => entry.songId !== songId);
  const nextOffset: number = historyIndex >= 0 && historyIndex < offset ? offset - 1 : offset;
  const rowIndex: number = songs.findIndex((song: Song): boolean => song.id === songId);
  return {
    entries: remaining,
    offset: nextOffset,
    confirmedSongCount: rowIndex >= 0 && rowIndex < confirmedSongCount ? confirmedSongCount - 1 : confirmedSongCount,
    rowIndex,
    reachedEnd: historyIndex >= 0 && nextOffset >= remaining.length
  };
}

export interface RecentPageRows {
  songs: Song[];
  confirmedSongCount: number;
  nextOffset: number;
}

export function mergeRecentPageRows(current: Song[], confirmedSongCount: number, page: MusicListPage,
  entries: readonly RecentPlayEntry[]): RecentPageRows {
  const songs: Song[] = MusicListSource.merge(current.slice(0, confirmedSongCount), page.songs);
  let nextOffset: number = page.nextOffset;
  if (page.retryRequired) {
    return { songs, confirmedSongCount, nextOffset };
  }
  let confirmed: number = songs.length;
  if (page.hasMore && current.length > confirmedSongCount) {
    const provisional: Map<string, Song> = new Map(current.slice(confirmedSongCount)
      .map((song: Song): [string, Song] => [song.id, song]));
    for (const song of songs) {
      provisional.delete(song.id);
    }
    for (let index: number = nextOffset; index < entries.length; index++) {
      const song: Song | undefined = provisional.get(entries[index].songId);
      if (song === undefined) {
        continue;
      }
      provisional.delete(song.id);
      songs.push(song);
      if (index === nextOffset) {
        nextOffset++;
        confirmed++;
      }
    }
  }
  return { songs, confirmedSongCount: confirmed, nextOffset };
}

export interface RecentPlayChanges {
  added: Song[];
  retained: Set<string>;
  nextOffset: number;
}

export function resolveRecentPlayChanges(previous: readonly RecentPlayEntry[], entries: readonly RecentPlayEntry[],
  offset: number): RecentPlayChanges {
  const previousById: Map<string, RecentPlayEntry> = new Map();
  const scanned: Set<string> = new Set();
  previous.forEach((entry: RecentPlayEntry, index: number): void => {
    previousById.set(entry.songId, entry);
    if (index < offset) {
      scanned.add(entry.songId);
    }
  });
  const added: Song[] = [];
  const retained: Set<string> = new Set();
  let nextOffset: number = 0;
  entries.forEach((entry: RecentPlayEntry, index: number): void => {
    const recorded: Song | undefined = previousById.get(entry.songId) === entry ? undefined : entry.song;
    if (recorded !== undefined) {
      added.push(recorded);
    } else {
      retained.add(entry.songId);
    }
    if (index === nextOffset && (recorded !== undefined || scanned.has(entry.songId))) {
      nextOffset++;
    }
  });
  return { added, retained, nextOffset };
}

export function omitRemovedPlays(page: MusicListPage, snapshot: readonly RecentPlayEntry[],
  entries: readonly RecentPlayEntry[]): MusicListPage {
  const retained: Set<string> = new Set(entries.map((entry: RecentPlayEntry): string => entry.songId));
  const nextOffset: number = snapshot.slice(0, page.nextOffset)
    .filter((entry: RecentPlayEntry): boolean => retained.has(entry.songId)).length;
  const hasMore: boolean = nextOffset < entries.length;
  return {
    songs: page.songs.filter((song: Song): boolean => retained.has(song.id)),
    nextOffset: nextOffset,
    hasMore: hasMore,
    retryRequired: hasMore && page.retryRequired === true
  };
}
