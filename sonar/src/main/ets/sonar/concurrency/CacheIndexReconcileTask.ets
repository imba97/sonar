import { Song } from '../api/SubsonicTypes';
import { CacheFileUtil } from '../common/CacheFileUtil';
import { Logger } from '../common/Logger';
import {
  MEDIA_INDEX_FILE, removeMediaFiles, replaceMediaIndex, saveMediaIndex, scanMediaCacheFiles
} from './MediaCacheIndexFiles';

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
  const parseMediaIndex = (text: string | null): CachedMediaFile[] | null => {
    if (text === null) {
      return null;
    }
    try {
      const records: CachedMediaFile[] = JSON.parse(text) as CachedMediaFile[];
      return Array.isArray(records) ? records : null;
    } catch (_err) {
      return null;
    }
  };
  const indexPath: string = `${offlineDirectory || directory}/${MEDIA_INDEX_FILE}`;
  const temporary: Map<string, number> = scanMediaCacheFiles(directory, extension);
  const offline: Map<string, number> =
    offlineDirectory.length > 0 ? scanMediaCacheFiles(offlineDirectory, extension) : temporary;
  const indexText: string | null = CacheFileUtil.readTextIfExists(indexPath);
  const primary: CachedMediaFile[] | null = parseMediaIndex(indexText);
  const backup: CachedMediaFile[] | null = primary === null && offlineDirectory.length > 0 ?
    parseMediaIndex(CacheFileUtil.readTextIfExists(indexPath + '.bak')) : null;
  if (primary === null && backup === null && offlineDirectory.length > 0 &&
    (indexText !== null || offline.size > 0)) {
    throw new Error('Offline audio index unavailable. Saved files retained.');
  }

  const entries: CachedMediaFile[] = [];
  const seen: Set<string> = new Set<string>();
  let usedBytes: number = 0;
  let changed: boolean = backup !== null || (indexText !== null && primary === null);
  for (const record of primary ?? backup ?? []) {
    if (record === null || typeof record.id !== 'string' || record.id.length === 0 || seen.has(record.id)) {
      changed = true;
      continue;
    }
    const sizes: Map<string, number> = record.keepOffline === true ? offline : temporary;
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
      if (record.song?.id === record.id && typeof record.song.title === 'string') {
        entry.song = record.song;
      }
    }
    entries.push(entry);
    changed = changed || record.sizeBytes !== actualSize;
  }

  let needsPersist: boolean = false;
  if (changed) {
    try {
      saveMediaIndex(indexPath, JSON.stringify(entries), offlineDirectory.length > 0);
    } catch (err) {
      needsPersist = true;
      Logger.warn('MediaCacheDisk', `repair index failed: ${(err as Error).message}`);
    }
  }
  // Persistent audio may outlive either index. Only the temporary cache is pruned.
  if (offlineDirectory.length === 0 || primary !== null || backup !== null) {
    removeMediaFiles(directory, temporary.keys());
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
