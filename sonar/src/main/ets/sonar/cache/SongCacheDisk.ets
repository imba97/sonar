import { fileIo } from '@kit.CoreFileKit';
import { CacheFileUtil } from '../common/CacheFileUtil';
import { Logger } from '../common/Logger';
import { ReconcileEntryInput, ReconcileFileStat } from '../concurrency/CacheIndexReconcileTask';
import { TaskPoolRunner } from '../concurrency/TaskPoolRunner';
import { MIN_CACHED_AUDIO_BYTES, SongCacheEntry, SongCacheIndex } from './SongCacheTypes';

const INDEX_FILE: string = 'index.json';
export const CACHED_AUDIO_EXTENSION: string = '.mp3';

export class SongCacheDisk {
  private readonly directory: string;

  constructor(directory: string) {
    this.directory = directory;
  }

  path(fileName: string): string {
    return `${this.directory}/${fileName}`;
  }

  async load(): Promise<Map<string, SongCacheEntry>> {
    CacheFileUtil.ensureDir(this.directory);
    const entries: Map<string, SongCacheEntry> = await this.readIndex();
    const files: ReconcileFileStat[] | null = this.scanFiles();
    if (files !== null && await this.reconcile(entries, files)) {
      await this.write(entries);
    }
    return entries;
  }

  async write(entries: Map<string, SongCacheEntry>): Promise<void> {
    CacheFileUtil.ensureDir(this.directory);
    const index: SongCacheIndex = { entries: Array.from(entries.values()) };
    try {
      CacheFileUtil.writeTextAtomic(this.path(INDEX_FILE), JSON.stringify(index));
    } catch (err) {
      Logger.warn('SongCacheDisk', `write index failed: ${(err as Error).message}`);
    }
  }

  private async readIndex(): Promise<Map<string, SongCacheEntry>> {
    const entries: Map<string, SongCacheEntry> = new Map<string, SongCacheEntry>();
    const text: string | null = CacheFileUtil.readTextFile(this.path(INDEX_FILE));
    if (text === null) {
      return entries;
    }
    try {
      const index: SongCacheIndex = await TaskPoolRunner.parseJsonText<SongCacheIndex>(text);
      const records: SongCacheEntry[] = index.entries ?? [];
      for (const record of records) {
        if (record.songId !== undefined && record.fileName !== undefined) {
          entries.set(record.songId, {
            songId: record.songId,
            fileName: record.fileName,
            sizeBytes: record.sizeBytes ?? 0,
            lastAccessedAt: record.lastAccessedAt ?? 0,
            completedAt: record.completedAt ?? 0
          });
        }
      }
    } catch (err) {
      Logger.warn('SongCacheDisk', `read index failed: ${(err as Error).message}`);
      entries.clear();
    }
    return entries;
  }

  private scanFiles(): ReconcileFileStat[] | null {
    let fileNames: string[];
    try {
      fileNames = fileIo.listFileSync(this.directory);
    } catch (err) {
      Logger.warn('SongCacheDisk', `list files failed: ${(err as Error).message}`);
      return null;
    }
    const files: ReconcileFileStat[] = [];
    for (const fileName of fileNames) {
      if (fileName.endsWith('.part')) {
        CacheFileUtil.removeIfExists(this.path(fileName));
      } else if (fileName.endsWith(CACHED_AUDIO_EXTENSION)) {
        files.push({ fileName: fileName, sizeBytes: CacheFileUtil.fileSize(this.path(fileName)) });
      }
    }
    return files;
  }

  private async reconcile(entries: Map<string, SongCacheEntry>, files: ReconcileFileStat[]): Promise<boolean> {
    const indexedFiles: ReconcileEntryInput[] = [];
    entries.forEach((entry: SongCacheEntry, songId: string) => {
      indexedFiles.push({
        id: songId,
        fileName: entry.fileName,
        sizeBytes: entry.sizeBytes,
        completedAt: entry.completedAt
      });
    });
    const result = await TaskPoolRunner.reconcileSongIndex(
      indexedFiles, files, MIN_CACHED_AUDIO_BYTES, CACHED_AUDIO_EXTENSION);
    for (const songId of result.staleIds) {
      const entry: SongCacheEntry | undefined = entries.get(songId);
      if (entry !== undefined) {
        const path: string = this.path(entry.fileName);
        if (CacheFileUtil.fileSize(path) < MIN_CACHED_AUDIO_BYTES) {
          CacheFileUtil.removeIfExists(path);
        }
        entries.delete(songId);
      }
    }
    for (const update of result.sizeUpdates) {
      const entry: SongCacheEntry | undefined = entries.get(update.id);
      if (entry !== undefined) {
        entry.sizeBytes = update.sizeBytes;
      }
    }
    // A crash between rename and index persistence can leave a complete file on disk.
    const now: number = Date.now();
    for (const orphan of result.orphans) {
      entries.set(orphan.songId, {
        songId: orphan.songId,
        fileName: orphan.fileName,
        sizeBytes: orphan.sizeBytes,
        lastAccessedAt: now,
        completedAt: now
      });
    }
    return result.staleIds.length > 0 || result.sizeUpdates.length > 0 || result.orphans.length > 0;
  }
}
