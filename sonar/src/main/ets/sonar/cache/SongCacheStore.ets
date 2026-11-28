import { MediaCacheDisk } from './MediaCacheDisk';
import { AutoCacheMode, CacheLimitGb, ManualSongDownloadTask } from './SongCacheTypes';

const KEY_USED_BYTES: string = 'songCacheUsedBytes';
const KEY_OFFLINE_BYTES: string = 'songCacheOfflineBytes';
const KEY_OFFLINE_REVISION: string = 'songCacheOfflineRevision';
const KEY_LIMIT_GB: string = 'songCacheLimitGb';
const KEY_AUTO_CACHE_MODE: string = 'songCacheAutoMode';

/** 缓存用量 AppStorage 单源，UI 通过 @StorageLink 订阅 */
export class SongCacheStore {
  private static readonly songListeners: Map<string, Set<() => void>> = new Map();

  static subscribeSong(id: string, listener: () => void): () => void {
    const listeners: Set<() => void> = SongCacheStore.songListeners.get(id) ?? new Set();
    listeners.add(listener);
    SongCacheStore.songListeners.set(id, listeners);
    return (): void => {
      listeners.delete(listener);
      if (listeners.size === 0 && SongCacheStore.songListeners.get(id) === listeners) {
        SongCacheStore.songListeners.delete(id);
      }
    };
  }

  static publishSong(id: string): void {
    const listeners: Set<() => void> | undefined = SongCacheStore.songListeners.get(id);
    if (listeners !== undefined) {
      for (const listener of Array.from(listeners)) {
        listener();
      }
    }
  }

  static refreshObservedSongs(): void {
    for (const id of Array.from(SongCacheStore.songListeners.keys())) {
      SongCacheStore.publishSong(id);
    }
  }

  static publishManualDownloads(tasks: ManualSongDownloadTask[]): void {
    AppStorage.setOrCreate<ManualSongDownloadTask[]>('songManualDownloads', tasks);
  }

  static ensureInitialized(): void {
    if (AppStorage.get<number>(KEY_USED_BYTES) === undefined) {
      AppStorage.setOrCreate<number>(KEY_USED_BYTES, 0);
    }
    if (AppStorage.get<number>(KEY_LIMIT_GB) === undefined) {
      AppStorage.setOrCreate<number>(KEY_LIMIT_GB, 2);
    }
    if (AppStorage.get<string>(KEY_AUTO_CACHE_MODE) === undefined) {
      AppStorage.setOrCreate<string>(KEY_AUTO_CACHE_MODE, 'wifi_only');
    }
  }

  static getUsedBytes(): number {
    const value: number | undefined = AppStorage.get<number>(KEY_USED_BYTES);
    return value ?? 0;
  }

  static getLimitGb(): number {
    const value: number | undefined = AppStorage.get<number>(KEY_LIMIT_GB);
    return value ?? 2;
  }

  static publishUsage(disk: MediaCacheDisk | null, changed: string[] = []): void {
    SongCacheStore.ensureInitialized();
    AppStorage.setOrCreate<number>(KEY_USED_BYTES, disk?.getUsedBytes() ?? 0);
    AppStorage.setOrCreate<number>(KEY_OFFLINE_BYTES, disk?.getOfflineBytes() ?? 0);
    AppStorage.setOrCreate<number>(KEY_OFFLINE_REVISION, disk?.getOfflineRevision() ?? 0);
    for (const id of changed) {
      SongCacheStore.publishSong(id);
    }
  }

  static publishLimitGb(limitGb: CacheLimitGb): void {
    SongCacheStore.ensureInitialized();
    AppStorage.setOrCreate<number>(KEY_LIMIT_GB, limitGb);
  }

  static getAutoCacheMode(): AutoCacheMode {
    const value: string | undefined = AppStorage.get<string>(KEY_AUTO_CACHE_MODE);
    if (value === 'off' || value === 'always' || value === 'wifi_only') {
      return value;
    }
    return 'wifi_only';
  }

  static publishAutoCacheMode(mode: AutoCacheMode): void {
    SongCacheStore.ensureInitialized();
    AppStorage.setOrCreate<string>(KEY_AUTO_CACHE_MODE, mode);
  }

  static formatBytes(bytes: number): string {
    if (bytes < 1024) {
      return `${bytes} B`;
    }
    if (bytes < 1024 * 1024) {
      return `${(bytes / 1024).toFixed(1)} KB`;
    }
    if (bytes < 1024 * 1024 * 1024) {
      return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
    }
    return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`;
  }
}
