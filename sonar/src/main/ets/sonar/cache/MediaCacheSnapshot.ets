import { Song } from '../api/SubsonicTypes';
import { CachedMediaFile } from '../concurrency/CacheIndexReconcileTask';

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
  const snapshot: CachedMediaFile[] = Array.from(entries, (entry: CachedMediaFile): CachedMediaFile => {
    const save: OfflineSave | undefined = pending.get(entry.id);
    if (save === undefined) {
      return entry;
    }
    if (save.promoteAudio) {
      promotions.push(save.fileName);
    }
    saves.push(save);
    return { id: entry.id, fileName: entry.fileName, sizeBytes: entry.sizeBytes, keepOffline: true, song: save.song };
  });
  return { entries: snapshot, saves, promotions };
}
