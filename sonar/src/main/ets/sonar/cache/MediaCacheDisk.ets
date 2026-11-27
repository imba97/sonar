import { fileIo } from '@kit.CoreFileKit';
import { CacheFileUtil } from '../common/CacheFileUtil';
import { Logger } from '../common/Logger';
import { CacheDiskFile, CachedMediaFile } from '../concurrency/CacheIndexReconcileTask';
import { TaskPoolRunner } from '../concurrency/TaskPoolRunner';
import { CachePersistScheduler } from './CachePersistScheduler';
import { MediaCacheScope } from './MediaCacheScope';

const INDEX_NAME: string = 'index.json';

export class MediaCacheDisk {
  private readonly directory: string;
  private readonly extension: string;
  private readonly minimumSize: number;
  private readonly persist: CachePersistScheduler = new CachePersistScheduler();
  // Oldest first. Persist the order so reopening the account retains the eviction order.
  private readonly entries: Map<string, CachedMediaFile> = new Map<string, CachedMediaFile>();
  private usedBytes: number = 0;

  constructor(directory: string, extension: string, minimumSize: number) {
    this.directory = directory;
    this.extension = extension;
    this.minimumSize = minimumSize;
  }

  fileName(id: string): string {
    return MediaCacheScope.digest(id) + this.extension;
  }

  path(fileName: string): string {
    return `${this.directory}/${fileName}`;
  }

  async load(): Promise<void> {
    CacheFileUtil.ensureDir(this.directory);
    try {
      const names: string[] = await fileIo.listFile(this.directory);
      const files: CacheDiskFile[] = [];
      for (const name of names) {
        if (name.endsWith('.part') || name === INDEX_NAME + '.tmp') {
          CacheFileUtil.removeIfExists(this.path(name));
        } else if (name.endsWith(this.extension) && /^[0-9a-f]{64}$/.test(name.slice(0, -this.extension.length))) {
          files.push({ fileName: name, sizeBytes: CacheFileUtil.fileSize(this.path(name)) });
        }
      }
      const result = await TaskPoolRunner.reconcileMediaIndex(
        CacheFileUtil.readTextFile(this.path(INDEX_NAME)) ?? '', files, this.minimumSize);
      for (const entry of result.entries) {
        this.entries.set(entry.id, entry);
        this.usedBytes += entry.sizeBytes;
      }
      for (const name of result.orphanFiles) {
        CacheFileUtil.removeIfExists(this.path(name));
      }
      if (result.changed) {
        await this.flush();
      }
    } catch (err) {
      Logger.warn('MediaCacheDisk', `load failed: ${(err as Error).message}`);
    }
  }

  resolve(id: string, touch: boolean): string | null {
    const entry: CachedMediaFile | undefined = this.entries.get(id);
    if (entry === undefined) {
      return null;
    }
    const path: string = this.path(entry.fileName);
    if (!CacheFileUtil.fileExists(path)) {
      this.remove(id);
      this.schedulePersist();
      return null;
    }
    if (touch) {
      this.touch(id);
    }
    return path;
  }

  touch(id: string): void {
    const entry: CachedMediaFile | undefined = this.entries.get(id);
    if (entry !== undefined) {
      this.entries.delete(id);
      this.entries.set(id, entry);
      this.schedulePersist();
    }
  }

  record(id: string, fileName: string, sizeBytes: number): void {
    const old: CachedMediaFile | undefined = this.entries.get(id);
    this.entries.delete(id);
    this.entries.set(id, { id: id, fileName: fileName, sizeBytes: sizeBytes });
    this.usedBytes += sizeBytes - (old?.sizeBytes ?? 0);
  }

  remove(id: string): void {
    const entry: CachedMediaFile | undefined = this.entries.get(id);
    if (entry !== undefined) {
      CacheFileUtil.removeIfExists(this.path(entry.fileName));
      this.entries.delete(id);
      this.usedBytes -= entry.sizeBytes;
    }
  }

  evict(limit: number, pinnedId: string): string[] {
    const removed: string[] = [];
    for (const id of this.entries.keys()) {
      if (this.usedBytes <= limit) {
        break;
      }
      if (id !== pinnedId) {
        this.remove(id);
        removed.push(id);
      }
    }
    return removed;
  }

  getUsedBytes(): number {
    return this.usedBytes;
  }

  flush(): Promise<void> {
    return this.persist.flushPersist(() => this.writeIndex());
  }

  private schedulePersist(): void {
    this.persist.schedulePersist(() => this.writeIndex());
  }

  private async writeIndex(): Promise<void> {
    try {
      CacheFileUtil.writeTextAtomic(this.path(INDEX_NAME), JSON.stringify(Array.from(this.entries.values())));
    } catch (err) {
      Logger.warn('MediaCacheDisk', `write index failed: ${(err as Error).message}`);
    }
  }
}
