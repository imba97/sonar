import { Song } from '../api/SubsonicTypes';
import { CancelToken } from '../network/transport/CancelToken';
import { SongCacheStore } from './SongCacheStore';
import { ManualSongDownloadTask, SongCacheStatus, SongDownloadOutcome } from './SongCacheTypes';

export interface ManualDownload {
  taskId: number;
  song: Song;
  completion: Promise<SongDownloadOutcome>;
  settle: (outcome: SongDownloadOutcome) => void;
}

export interface ManualDownloadTransfer {
  id: string;
  token: CancelToken;
  manual: ManualDownload | null;
  committing: boolean;
}

type ManualCancellation = 'queued' | 'active' | 'none';

export class ManualSongDownloads {
  private static nextTaskId: number = 0;
  private readonly queued: Map<string, ManualDownload> = new Map();

  static create(song: Song): ManualDownload {
    let settle: (outcome: SongDownloadOutcome) => void = (): void => {};
    const completion: Promise<SongDownloadOutcome> = new Promise((resolve) => { settle = resolve; });
    return { taskId: ++ManualSongDownloads.nextTaskId, song: song, completion: completion, settle: settle };
  }

  status(songId: string, active: ManualDownloadTransfer | null): SongCacheStatus {
    if (active?.manual) {
      return active.committing ? 'saving' : 'downloading';
    }
    return this.queued.has(songId) ? 'queued' : 'none';
  }

  has(songId: string): boolean {
    return this.queued.has(songId);
  }

  enqueue(songId: string, request: ManualDownload): void {
    this.queued.set(songId, request);
  }

  take(songId: string): ManualDownload | null {
    const request: ManualDownload | null = this.queued.get(songId) ?? null;
    this.queued.delete(songId);
    return request;
  }

  cancel(songId: string, active: ManualDownloadTransfer | null, taskId?: number): ManualCancellation {
    const queued: ManualDownload | undefined = this.queued.get(songId);
    const request: ManualDownload | null = queued ?? active?.manual ?? null;
    if (request === null || (taskId !== undefined && request.taskId !== taskId)) {
      return 'none';
    }
    if (queued !== undefined) {
      this.queued.delete(songId);
      queued.settle('cancelled');
      return 'queued';
    }
    if (active !== null && !active.committing) {
      active.token.cancel();
      return 'active';
    }
    return 'none';
  }

  cancelQueued(): void {
    for (const request of this.queued.values()) {
      request.settle('cancelled');
    }
    this.queued.clear();
  }

  publish(active: ManualDownloadTransfer | null): void {
    const tasks: ManualSongDownloadTask[] = [];
    if (active !== null && active.manual !== null && !active.token.isCancelled) {
      tasks.push({
        songId: active.id, taskId: active.manual.taskId, title: active.manual.song.title,
        phase: active.committing ? 'saving' : 'downloading'
      });
    }
    this.queued.forEach((request: ManualDownload, songId: string): void => {
      tasks.push({ songId: songId, taskId: request.taskId, title: request.song.title, phase: 'queued' });
    });
    SongCacheStore.publishManualDownloads(tasks);
  }
}
