import { Song } from '../api/SubsonicTypes';
import { CachedMediaFile } from '../concurrency/CacheIndexReconcileTask';

export interface OfflineSongCatalog {
  savedSongs(): Song[];
  savedPath(id: string): string | null;
  getOfflineRevision(): number;
}

export interface OfflineSave {
  song: Song;
  fileName: string;
  promoteAudio: boolean;
  completion: Promise<boolean>;
  settle: (saved: boolean) => void;
}

export interface MediaCacheSnapshot {
  entries: CachedMediaFile[];
  saves: OfflineSave[];
  promotions: string[];
}

export function mediaCacheSnapshot(entries: Iterable<CachedMediaFile>,
  pending: Map<string, OfflineSave>): MediaCacheSnapshot {
  // Keep pending saves out of the live entries until the snapshot is committed.
  const saves: OfflineSave[] = [];
  const promotions: string[] = [];
  if (pending.size === 0) {
    return { entries: Array.from(entries), saves, promotions };
  }
  const snapshot: CachedMediaFile[] = [];
  const newlySaved: CachedMediaFile[] = [];
  for (const entry of entries) {
    const save: OfflineSave | undefined = pending.get(entry.id);
    if (save === undefined) {
      snapshot.push(entry);
      continue;
    }
    if (save.promoteAudio) {
      promotions.push(save.fileName);
    }
    saves.push(save);
    const updated: CachedMediaFile = {
      id: entry.id, fileName: entry.fileName, sizeBytes: entry.sizeBytes, keepOffline: true, song: save.song
    };
    if (entry.keepOffline === true) {
      snapshot.push(updated);
    } else {
      newlySaved.push(updated);
    }
  }
  return { entries: snapshot.concat(newlySaved), saves, promotions };
}
