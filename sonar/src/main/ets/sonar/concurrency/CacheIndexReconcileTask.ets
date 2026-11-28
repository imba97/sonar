import { fileIo } from '@kit.CoreFileKit';
import { Song } from '../api/SubsonicTypes';
import { CacheFileUtil } from '../common/CacheFileUtil';
import { Logger } from '../common/Logger';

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
export function loadCacheIndex(directory: string, extension: string, minimumSize: number): CacheIndexResult {
  const indexName: string = 'index.json';
  const indexPath: string = `${directory}/${indexName}`;
  CacheFileUtil.ensureDir(directory);
  const names: string[] = fileIo.listFileSync(directory);
  const indexText: string = CacheFileUtil.readTextFile(indexPath) ?? '';
  const sizes: Map<string, number> = new Map<string, number>();
  for (const name of names) {
    if (name.endsWith('.part') || name === indexName + '.tmp') {
      CacheFileUtil.removeIfExists(`${directory}/${name}`);
    } else if (name.endsWith(extension) && /^[0-9a-f]{64}$/.test(name.slice(0, -extension.length))) {
      sizes.set(name, CacheFileUtil.fileSize(`${directory}/${name}`));
    }
  }

  let records: CachedMediaFile[] = [];
  let changed: boolean = false;
  if (indexText.length > 0) {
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

  const entries: CachedMediaFile[] = [];
  const seen: Set<string> = new Set<string>();
  let usedBytes: number = 0;
  for (const record of records) {
    if (record === null || typeof record.id !== 'string' || record.id.length === 0 || seen.has(record.id)) {
      changed = true;
      continue;
    }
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

  // Only unreferenced and invalid files remain in the directory scan.
  for (const name of sizes.keys()) {
    CacheFileUtil.removeIfExists(`${directory}/${name}`);
  }
  let needsPersist: boolean = false;
  if (changed) {
    try {
      CacheFileUtil.writeTextAtomic(indexPath, JSON.stringify(entries));
    } catch (err) {
      needsPersist = true;
      Logger.warn('MediaCacheDisk', `repair index failed: ${(err as Error).message}`);
    }
  }
  return { entries: entries, usedBytes: usedBytes, needsPersist: needsPersist };
}

@Concurrent
export function writeCacheIndex(directory: string, entries: CachedMediaFile[]): void {
  CacheFileUtil.writeTextAtomic(`${directory}/index.json`, JSON.stringify(entries));
}
