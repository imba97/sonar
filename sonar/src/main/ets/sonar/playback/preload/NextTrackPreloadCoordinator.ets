import { Logger } from '../../common/Logger';
import { StreamResource } from '../../network/media/StreamResource';
import { NEXT_PRELOAD_REMAINING_MS, PreloadContext } from './NextTrackPreloadTypes';

export interface PreloadDeps {
  openStream: (songId: string) => StreamResource;
  prepareStandby: (resource: StreamResource, durationMs: number) => void;
  cancelStandby: (resource: StreamResource) => void;
  enqueueDownload: (songId: string) => void;
  cancelDownload: (songId: string) => void;
  isComplete: (songId: string) => boolean;
  shouldAutoCacheNow: () => boolean;
  isStandbyCapable: () => boolean;
}

interface StandbyPreload {
  kind: 'standby';
  resource: StreamResource;
}

interface DownloadPreload {
  kind: 'download';
}

export class NextTrackPreloadCoordinator {
  private readonly deps: PreloadDeps;
  private active: StandbyPreload | DownloadPreload | null = null;
  private nextSongId: string = '';
  private standbyFailed: boolean = false;

  constructor(deps: PreloadDeps) {
    this.deps = deps;
  }

  onProgressTick(context: PreloadContext): void {
    const next: string = context.nextSong.id;
    if (next !== this.nextSongId) {
      this.reset(context.currentSongId);
      this.nextSongId = next;
    }
    if (this.active?.kind === 'download' && !this.deps.shouldAutoCacheNow()) {
      this.cancelActive();
    }
    if (context.remainingMs > NEXT_PRELOAD_REMAINING_MS || this.deps.isComplete(next)) {
      this.cancelActive();
      this.standbyFailed = false;
      return;
    }
    if (context.phase !== 'playing' || context.remainingMs <= 0 || this.active !== null) {
      return;
    }
    if (!this.standbyFailed && this.deps.isStandbyCapable()) {
      const resource: StreamResource = this.deps.openStream(next);
      const durationMs: number = context.nextSong.duration > 0 ? context.nextSong.duration * 1000 : 0;
      this.active = { kind: 'standby', resource };
      this.deps.prepareStandby(resource, durationMs);
    } else if (next !== context.currentSongId && this.deps.shouldAutoCacheNow()) {
      this.active = { kind: 'download' };
      this.deps.enqueueDownload(next);
    }
    if (this.active !== null) {
      Logger.debug('NextTrackPreload', `started strategy=${this.active.kind} songId=${next}`);
    }
  }

  retainForSelection(songId: string): void {
    if (this.nextSongId !== songId) {
      this.reset();
    }
  }

  finishSelection(songId: string): void {
    if (this.nextSongId === songId) {
      this.reset(songId);
    }
  }

  reset(keepDownloadFor: string = ''): void {
    this.cancelActive(keepDownloadFor);
    this.nextSongId = '';
    this.standbyFailed = false;
  }

  suspendForBuffering(currentSongId: string): void {
    this.cancelActive(currentSongId);
    this.deps.cancelDownload(currentSongId);
  }

  onEndpointChanged(): void {
    if (this.active?.kind === 'standby' || !this.deps.shouldAutoCacheNow()) {
      this.cancelActive();
    }
    this.standbyFailed = false;
  }

  handleStandbyPrepareFailed(resource: StreamResource): void {
    if (this.active?.kind === 'standby' && this.active.resource === resource) {
      this.active = null;
      this.standbyFailed = true;
    }
  }

  private cancelActive(keepDownloadFor: string = ''): void {
    const active: StandbyPreload | DownloadPreload | null = this.active;
    this.active = null;
    if (active?.kind === 'standby') {
      this.deps.cancelStandby(active.resource);
    } else if (active?.kind === 'download' && this.nextSongId !== keepDownloadFor) {
      this.deps.cancelDownload(this.nextSongId);
    }
  }
}
