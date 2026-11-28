import { Song } from '../api/SubsonicTypes';
import { CacheFileUtil } from '../common/CacheFileUtil';
import { Logger } from '../common/Logger';
import { MEDIA_INDEX_FILE, removeMediaFiles, replaceMediaIndex, scanMediaCacheFiles } from './MediaCacheIndexFiles';

export interface CachedMediaFile {
  id: string;
  fileName: string;
  sizeBytes: number;
  keepOffline?: boolean;
  song?: Song;
}

export interface CacheIndexResult {
  entries: CachedMediaFile[];
  usedBytes: number;
  needsPersist: boolean;
}

@Concurrent
export function loadCacheIndex(directory: string, extension: string, minimumSize: number,
  offlineDirectory: string): CacheIndexResult {
  const indexPath: string = `${offlineDirectory || directory}/${MEDIA_INDEX_FILE}`;
  const oldIndexPath: string = `${directory}/${MEDIA_INDEX_FILE}`;
  const storedIndex: string | null = offlineDirectory.length > 0 ?
    CacheFileUtil.readTextIfExists(indexPath) : CacheFileUtil.readTextFile(indexPath);
  const legacyIndex: string | null =
    storedIndex === null && offlineDirectory.length > 0 ? CacheFileUtil.readTextFile(oldIndexPath) : null;
  const indexText: string = storedIndex ?? legacyIndex ?? '';
  let records: CachedMediaFile[] = [];
  let changed: boolean = false;
  if (indexText.length > 0 || storedIndex !== null) {
    try {
      const parsed: CachedMediaFile[] = JSON.parse(indexText) as CachedMediaFile[];
      if (Array.isArray(parsed)) {
        records = parsed;
      } else {
        changed = true;
      }
    } catch (_err) {
      changed = true;
    }
  }
  if (changed && storedIndex !== null && offlineDirectory.length > 0) {
    // Keep persistent user files intact if their index could not be parsed.
    throw new Error('Invalid offline audio index');
  }
  const temporary: Map<string, number> = scanMediaCacheFiles(directory, extension);
  const offline: Map<string, number> =
    offlineDirectory.length > 0 ? scanMediaCacheFiles(offlineDirectory, extension) : temporary;

  const entries: CachedMediaFile[] = [];
  const migrate: string[] = [];
  const seen: Set<string> = new Set<string>();
  let usedBytes: number = 0;
  for (const record of records) {
    if (record === null || typeof record.id !== 'string' || record.id.length === 0 || seen.has(record.id)) {
      changed = true;
      continue;
    }
    const sizes: Map<string, number> = record.keepOffline === true && legacyIndex === null ? offline : temporary;
    const actualSize: number = sizes.get(record.fileName) ?? 0;
    if (actualSize < minimumSize) {
      changed = true;
      continue;
    }
    seen.add(record.id);
    sizes.delete(record.fileName);
    usedBytes += actualSize;
    const entry: CachedMediaFile = { id: record.id, fileName: record.fileName, sizeBytes: actualSize };
    if (record.keepOffline === true) {
      entry.keepOffline = true;
      if (legacyIndex !== null) {
        migrate.push(entry.fileName);
      }
      if (record.song?.id === record.id && typeof record.song.title === 'string') {
        entry.song = record.song;
      }
    }
    entries.push(entry);
    changed = changed || record.sizeBytes !== actualSize;
  }

  let needsPersist: boolean = false;
  if (legacyIndex !== null) {
    try {
      replaceMediaIndex(directory, offlineDirectory, JSON.stringify(entries), migrate);
      removeMediaFiles(directory, migrate);
      for (const name of migrate) {
        offline.delete(name);
      }
      CacheFileUtil.removeIfExists(oldIndexPath);
    } catch (err) {
      // The original cache files remain readable if the new index cannot be committed.
      for (const entry of entries) {
        entry.keepOffline = undefined;
        entry.song = undefined;
      }
      Logger.warn('MediaCacheDisk', `move offline songs failed: ${(err as Error).message}`);
    }
  } else if (changed) {
    try {
      CacheFileUtil.writeTextAtomic(indexPath, JSON.stringify(entries));
    } catch (err) {
      needsPersist = true;
      Logger.warn('MediaCacheDisk', `repair index failed: ${(err as Error).message}`);
    }
  }
  // Only unreferenced and invalid files remain in the directory scans.
  removeMediaFiles(directory, temporary.keys());
  if (offlineDirectory.length > 0) {
    removeMediaFiles(offlineDirectory, offline.keys());
  }
  return { entries: entries, usedBytes: usedBytes, needsPersist: needsPersist };
}

@Concurrent
export function writeCacheIndex(directory: string, offlineDirectory: string, entries: CachedMediaFile[],
  promotions: string[]): void {
  replaceMediaIndex(directory, offlineDirectory, JSON.stringify(entries), promotions);
}

@Concurrent
export function checkCachedAudioFiles(paths: string[], minimumSize: number): boolean[] {
  return paths.map((path: string): boolean => path.length > 0 && CacheFileUtil.fileSize(path) >= minimumSize);
}
