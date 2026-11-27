export interface CachedMediaFile {
  id: string;
  fileName: string;
  sizeBytes: number;
}

export interface CacheDiskFile {
  fileName: string;
  sizeBytes: number;
}

export interface CacheIndexResult {
  entries: CachedMediaFile[];
  orphanFiles: string[];
  changed: boolean;
}

@Concurrent
export function reconcileCacheIndex(
  indexText: string,
  files: CacheDiskFile[],
  minimumSize: number
): CacheIndexResult {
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

  const sizes: Map<string, number> = new Map<string, number>();
  for (const file of files) {
    sizes.set(file.fileName, file.sizeBytes);
  }
  const entries: CachedMediaFile[] = [];
  const seen: Set<string> = new Set<string>();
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
    entries.push({ id: record.id, fileName: record.fileName, sizeBytes: actualSize });
    changed = changed || record.sizeBytes !== actualSize;
  }
  return { entries: entries, orphanFiles: Array.from(sizes.keys()), changed: changed };
}
