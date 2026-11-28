import { Song } from '../api/SubsonicTypes';
import { CacheFileUtil } from '../common/CacheFileUtil';
import { DeferredWrites } from '../common/DeferredWrites';
import { Logger } from '../common/Logger';
import { CacheIndexResult, CachedMediaFile } from '../concurrency/CacheIndexReconcileTask';
import { TaskPoolRunner } from '../concurrency/TaskPoolRunner';
import { MediaCacheScope } from './MediaCacheScope';
import { MediaCacheSnapshot, OfflineSave, OfflineSongCatalog, mediaCacheSnapshot } from './MediaCacheSnapshot';

export interface MediaCacheRecordResult {
  evicted: string[];
  offlineSaveFailed: boolean;
}

export class MediaCacheDisk implements OfflineSongCatalog {
  private readonly directory: string;
  private readonly offlineDirectory: string;
  private readonly extension: string;
  private readonly minimumSize: number;
  private readonly persist: DeferredWrites;
  // Oldest first by access for temporary files and by save order for offline files.
  private readonly entries: Map<string, CachedMediaFile> = new Map<string, CachedMediaFile>();
  private readonly pendingOffline: Map<string, OfflineSave> = new Map<string, OfflineSave>();
  private usedBytes: number = 0;
  private offlineBytes: number = 0;
  private offlineRevision: number = 0;
  private newestId: string = '';

  constructor(directory: string, extension: string, minimumSize: number, offlineDirectory: string = '') {
    this.directory = directory;
    this.offlineDirectory = offlineDirectory;
    this.extension = extension;
    this.minimumSize = minimumSize;
    this.persist = new DeferredWrites(() => this.writeIndex(), 5000);
  }

  fileName(id: string): string {
    return MediaCacheScope.digest(id) + this.extension;
  }

  path(fileName: string, keepOffline: boolean = false): string {
    const directory: string = keepOffline && this.offlineDirectory.length > 0 ? this.offlineDirectory : this.directory;
    return `${directory}/${fileName}`;
  }

  hasEntry(id: string): boolean {
    return this.entries.has(id);
  }

  async load(): Promise<boolean> {
    try {
      const result: CacheIndexResult = await TaskPoolRunner.loadMediaIndex(
        this.directory, this.extension, this.minimumSize, this.offlineDirectory);
      this.entries.clear();
      this.offlineBytes = 0;
      for (const entry of result.entries) {
        this.entries.set(entry.id, entry);
        if (entry.keepOffline === true) {
          this.offlineBytes += entry.sizeBytes;
        }
      }
      this.usedBytes = result.usedBytes;
      this.offlineRevision++;
      this.newestId = result.entries[result.entries.length - 1]?.id ?? '';
      if (result.needsPersist) {
        this.persist.markDirty();
        this.persist.schedulePersist();
      }
      return true;
    } catch (err) {
      Logger.warn('MediaCacheDisk', `load failed: ${(err as Error).message}`);
      return false;
    }
  }

  resolve(id: string, touch: boolean): string | null {
    const entry: CachedMediaFile | undefined = this.entries.get(id);
    if (entry === undefined) {
      return null;
    }
    const path: string = this.path(entry.fileName, entry.keepOffline === true);
    if (CacheFileUtil.fileSize(path) < this.minimumSize) {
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
    if (entry !== undefined && entry.keepOffline !== true && id !== this.newestId) {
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
    const entry: CachedMediaFile = { id: id, fileName: fileName, sizeBytes: sizeBytes };
    if (old?.keepOffline === true) {
      entry.keepOffline = true;
      entry.song = old.song;
      this.offlineBytes += sizeBytes - old.sizeBytes;
    } else {
      this.entries.delete(id);
      this.newestId = id;
    }
    this.entries.set(id, entry);
    this.usedBytes += sizeBytes - (old?.sizeBytes ?? 0);
    this.persist.markDirty();
  }

  async storeWithinLimit(id: string, fileName: string, sizeBytes: number, limit: number, pinnedId: string,
    song?: Song): Promise<MediaCacheRecordResult> {
    this.record(id, fileName, sizeBytes);
    const evicted: string[] = this.evict(limit, pinnedId);
    if (song !== undefined && !evicted.includes(id)) {
      return { evicted, offlineSaveFailed: !await this.keepOffline(song) };
    }
    await this.flush();
    return { evicted, offlineSaveFailed: false };
  }

  keepOffline(song: Song): Promise<boolean> {
    const pending: OfflineSave | undefined = this.pendingOffline.get(song.id);
    if (pending !== undefined) {
      return pending.completion;
    }
    const entry: CachedMediaFile | undefined = this.entries.get(song.id);
    if (entry === undefined) {
      return Promise.resolve(false);
    }
    if (entry.keepOffline === true && entry.song !== undefined) {
      return Promise.resolve(true);
    }
    let settle: (saved: boolean) => void = (): void => {};
    const completion: Promise<boolean> = new Promise((resolve) => { settle = resolve; });
    const promoteAudio: boolean = entry.keepOffline !== true && this.offlineDirectory.length > 0;
    this.pendingOffline.set(song.id, { song, fileName: entry.fileName, promoteAudio, completion, settle });
    this.persist.markDirty();
    void this.persist.flush();
    return completion;
  }

  isKeptOffline(id: string): boolean {
    return this.entries.get(id)?.keepOffline === true;
  }

  isSavingOffline(id: string): boolean {
    return this.pendingOffline.has(id);
  }

  remove(id: string): boolean {
    const entry: CachedMediaFile | undefined = this.entries.get(id);
    if (entry === undefined || !CacheFileUtil.removeIfExists(this.path(entry.fileName, entry.keepOffline === true))) {
      return false;
    }
    this.entries.delete(id);
    this.pendingOffline.get(id)?.settle(false);
    this.pendingOffline.delete(id);
    this.usedBytes -= entry.sizeBytes;
    if (entry.keepOffline === true) {
      this.offlineBytes -= entry.sizeBytes;
      this.offlineRevision++;
    }
    if (id === this.newestId) {
      this.newestId = '';
    }
    this.persist.markDirty();
    return true;
  }

  evict(limit: number, pinnedId: string): string[] {
    const removed: string[] = [];
    const target: number = Math.max(limit, this.reservedBytes(pinnedId));
    for (const entry of this.entries.values()) {
      if (this.usedBytes <= target) {
        break;
      }
      if (entry.id !== pinnedId && !this.isReservedOffline(entry) && this.remove(entry.id)) {
        removed.push(entry.id);
      }
    }
    return removed;
  }

  getUsedBytes(): number {
    return this.usedBytes;
  }

  getOfflineBytes(): number {
    return this.offlineBytes;
  }

  getOfflineRevision(): number {
    return this.offlineRevision;
  }

  savedPath(id: string): string | null {
    const entry: CachedMediaFile | undefined = this.entries.get(id);
    return entry?.keepOffline === true ? this.path(entry.fileName, true) : null;
  }

  savedSongs(): Song[] {
    const songs: Song[] = [];
    for (const entry of this.entries.values()) {
      if (entry.keepOffline === true) {
        songs.push(entry.song ?? {
          id: entry.id, parent: '', isDir: false, title: '未知曲目', artist: '', album: '',
          duration: 0, size: entry.sizeBytes
        });
      }
    }
    return songs.reverse();
  }

  availableFor(id: string, limit: number, pinnedId: string): number {
    return Math.max(0, limit - this.reservedBytes(pinnedId, id));
  }

  private reservedBytes(pinnedId: string, replacingId: string = ''): number {
    let offline: number = this.offlineBytes;
    for (const id of this.pendingOffline.keys()) {
      const entry: CachedMediaFile | undefined = this.entries.get(id);
      if (entry !== undefined && entry.keepOffline !== true) {
        offline += entry.sizeBytes;
      }
    }
    const replacing: CachedMediaFile | undefined = this.entries.get(replacingId);
    const pinned: CachedMediaFile | undefined = this.entries.get(pinnedId);
    const replacingBytes: number = replacing !== undefined && this.isReservedOffline(replacing) ? replacing.sizeBytes : 0;
    const pinnedBytes: number =
      pinnedId !== replacingId && pinned !== undefined && !this.isReservedOffline(pinned) ? pinned.sizeBytes : 0;
    return offline - replacingBytes + pinnedBytes;
  }

  private isReservedOffline(entry: CachedMediaFile): boolean {
    return entry.keepOffline === true || this.isSavingOffline(entry.id);
  }

  flush(): Promise<void> {
    return this.persist.flush();
  }

  close(): Promise<void> {
    return this.persist.close();
  }

  private async writeIndex(): Promise<boolean> {
    const snapshot: MediaCacheSnapshot = mediaCacheSnapshot(this.entries.values(), this.pendingOffline);
    let written: boolean = false;
    try {
      await TaskPoolRunner.writeMediaIndex(this.directory, this.offlineDirectory, snapshot.entries, snapshot.promotions);
      written = true;
    } catch (err) {
      Logger.warn('MediaCacheDisk', `write index failed: ${(err as Error).message}`);
    }
    for (const save of snapshot.saves) {
      this.finishOfflineSave(save, written);
    }
    return written;
  }

  private finishOfflineSave(save: OfflineSave, written: boolean): void {
    const id: string = save.song.id;
    if (this.pendingOffline.get(id) !== save) {
      if (written && save.promoteAudio) {
        CacheFileUtil.removeIfExists(this.path(save.fileName, true));
      }
      return;
    }
    this.pendingOffline.delete(id);
    const entry: CachedMediaFile | undefined = this.entries.get(id);
    if (written && entry !== undefined) {
      if (entry.keepOffline !== true) {
        this.offlineBytes += entry.sizeBytes;
        this.entries.delete(id);
        this.entries.set(id, entry);
        this.newestId = id;
      }
      entry.keepOffline = true;
      entry.song = save.song;
      this.offlineRevision++;
      if (save.promoteAudio) {
        CacheFileUtil.removeIfExists(this.path(save.fileName));
      }
    }
    save.settle(written && entry !== undefined);
  }
}
