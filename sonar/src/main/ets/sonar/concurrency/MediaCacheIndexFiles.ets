import { fileIo } from '@kit.CoreFileKit';
import { CacheFileUtil } from '../common/CacheFileUtil';

export const MEDIA_INDEX_FILE: string = 'index.json';

export function scanMediaCacheFiles(directory: string, extension: string): Map<string, number> {
  CacheFileUtil.ensureDir(directory);
  const sizes: Map<string, number> = new Map<string, number>();
  for (const name of fileIo.listFileSync(directory)) {
    const path: string = `${directory}/${name}`;
    if (name.endsWith('.part') || name === MEDIA_INDEX_FILE + '.tmp') {
      CacheFileUtil.removeIfExists(path);
    } else if (name.endsWith(extension) && /^[0-9a-f]{64}$/.test(name.slice(0, -extension.length))) {
      sizes.set(name, CacheFileUtil.fileSize(path));
    }
  }
  return sizes;
}

export function removeMediaFiles(directory: string, names: Iterable<string>): void {
  for (const name of names) {
    CacheFileUtil.removeIfExists(`${directory}/${name}`);
  }
}

export function replaceMediaIndex(cacheDirectory: string, offlineDirectory: string, indexText: string,
  promotions: string[]): void {
  const indexDirectory: string = offlineDirectory || cacheDirectory;
  const copied: string[] = [];
  try {
    if (promotions.length > 0) {
      CacheFileUtil.ensureDir(offlineDirectory);
    }
    for (const name of promotions) {
      const target: string = `${offlineDirectory}/${name}`;
      const part: string = target + '.part';
      try {
        fileIo.copyFileSync(`${cacheDirectory}/${name}`, part);
        fileIo.renameSync(part, target);
      } finally {
        CacheFileUtil.removeIfExists(part);
      }
      copied.push(name);
    }
    CacheFileUtil.writeTextAtomic(`${indexDirectory}/${MEDIA_INDEX_FILE}`, indexText);
  } catch (err) {
    removeMediaFiles(offlineDirectory, copied);
    throw err as Error;
  }
}
