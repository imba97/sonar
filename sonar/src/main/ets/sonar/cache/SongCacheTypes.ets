export type AutoCacheMode = 'off' | 'always' | 'wifi_only';

export type CacheLimitGb = 1 | 2 | 5 | 10;

export type SongDownloadOutcome = 'completed' | 'failed' | 'cancelled' | 'cacheFull';
export type SongCacheStatus = 'none' | 'queued' | 'downloading' | 'cached' | 'saved';
export type SongCacheRemoval = 'removed' | 'missing' | 'inUse' | 'unavailable' | 'failed';

export interface ManualSongDownloadTask {
  songId: string;
  taskId: number;
  title: string;
  phase: 'queued' | 'downloading' | 'saving';
}

export interface SongDownloadRequest {
  state: 'queued' | 'inProgress' | 'cached' | 'unavailable';
  completion?: Promise<SongDownloadOutcome>;
}

export const MIN_CACHED_AUDIO_BYTES: number = 4096;

export class SongCacheLimitError extends Error {
  constructor() {
    super('Audio exceeds the available cache space');
  }
}
