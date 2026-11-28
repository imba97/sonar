import { CacheFileUtil } from '../common/CacheFileUtil';
import { DeferredWrites } from '../common/DeferredWrites';
import { Logger } from '../common/Logger';
import { CacheIndexResult, CachedMediaFile } from '../concurrency/CacheIndexReconcileTask';
import { TaskPoolRunner } from '../concurrency/TaskPoolRunner';
import { MediaCacheScope } from './MediaCacheScope';

export class MediaCacheDisk {
  private readonly directory: string;
  private readonly extension: string;
  private readonly minimumSize: number;
  private readonly persist: DeferredWrites;
  // Oldest first. Persist the order so reopening the account retains the eviction order.
  private readonly entries: Map<string, CachedMediaFile> = new Map<string, CachedMediaFile>();
  private usedBytes: number = 0;
  private newestId: string = '';

  constructor(directory: string, extension: string, minimumSize: number) {
    this.directory = directory;
    this.extension = extension;
    this.minimumSize = minimumSize;
    this.persist = new DeferredWrites(() => this.writeIndex(), 5000);
  }

  fileName(id: string): string {
    return MediaCacheScope.digest(id) + this.extension;
  }

  path(fileName: string): string {
    return `${this.directory}/${fileName}`;
  }

  hasEntry(id: string): boolean {
    return this.entries.has(id);
  }

  async load(): Promise<void> {
    try {
      const result: CacheIndexResult = await TaskPoolRunner.loadMediaIndex(
        this.directory, this.extension, this.minimumSize);
      this.entries.clear();
      for (const entry of result.entries) {
        this.entries.set(entry.id, entry);
      }
      this.usedBytes = result.usedBytes;
      this.newestId = result.entries[result.entries.length - 1]?.id ?? '';
      if (result.needsPersist) {
        this.persist.markDirty();
        this.persist.schedulePersist();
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
      this.persist.schedulePersist();
      return null;
    }
    if (touch) {
      this.touch(id);
    }
    return path;
  }

  touch(id: string): void {
    const entry: CachedMediaFile | undefined = this.entries.get(id);
    if (entry !== undefined && id !== this.newestId) {
      this.entries.delete(id);
      this.entries.set(id, entry);
      this.newestId = id;
      this.persist.markDirty();
      this.persist.schedulePersist();
    }
  }

  record(id: string, fileName: string, sizeBytes: number): void {
    const old: CachedMediaFile | undefined = this.entries.get(id);
    if (id === this.newestId && old?.fileName === fileName && old.sizeBytes === sizeBytes) {
      return;
    }
    this.entries.delete(id);
    this.entries.set(id, { id: id, fileName: fileName, sizeBytes: sizeBytes });
    this.usedBytes += sizeBytes - (old?.sizeBytes ?? 0);
    this.newestId = id;
    this.persist.markDirty();
  }

  remove(id: string): boolean {
    const entry: CachedMediaFile | undefined = this.entries.get(id);
    if (entry === undefined || !CacheFileUtil.removeIfExists(this.path(entry.fileName))) {
      return false;
    }
    this.entries.delete(id);
    this.usedBytes -= entry.sizeBytes;
    if (id === this.newestId) {
      this.newestId = '';
    }
    this.persist.markDirty();
    return true;
  }

  evict(limit: number, pinnedId: string): string[] {
    const removed: string[] = [];
    for (const id of this.entries.keys()) {
      if (this.usedBytes <= limit) {
        break;
      }
      if (id !== pinnedId && this.remove(id)) {
        removed.push(id);
      }
    }
    return removed;
  }

  getUsedBytes(): number {
    return this.usedBytes;
  }

  availableFor(id: string, limit: number, pinnedId: string): number {
    const reserved: number = id === pinnedId ? 0 : this.entries.get(pinnedId)?.sizeBytes ?? 0;
    return Math.max(0, limit - reserved);
  }

  flush(): Promise<void> {
    return this.persist.flush();
  }

  close(): Promise<void> {
    return this.persist.close();
  }

  private async writeIndex(): Promise<boolean> {
    try {
      await TaskPoolRunner.writeMediaIndex(this.directory, Array.from(this.entries.values()));
      return true;
    } catch (err) {
      Logger.warn('MediaCacheDisk', `write index failed: ${(err as Error).message}`);
      return false;
    }
  }
}
