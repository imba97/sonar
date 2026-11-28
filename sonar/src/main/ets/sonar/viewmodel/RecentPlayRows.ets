import { Song } from '../api/SubsonicTypes';
import { RecentPlayEntry } from '../settings/RecentPlayHistoryStore';
import { MusicListPage } from './MusicListSource';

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
