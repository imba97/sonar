import { Logger } from '../../common/Logger';
import { StreamResource } from '../../network/media/StreamResource';
import { NextTrackPreloadStrategy, PreloadDeps } from './NextTrackPreloadStrategy';
import { NEXT_PRELOAD_REMAINING_MS, PreloadContext, PreloadHandle } from './NextTrackPreloadTypes';
import { PlayerStandbyPreloadStrategy } from './PlayerStandbyPreloadStrategy';
import { SongCacheDownloadPreloadStrategy } from './SongCacheDownloadPreloadStrategy';
import { StreamWarmupPreloadStrategy } from './StreamWarmupPreloadStrategy';

export class NextTrackPreloadCoordinator {
  private readonly deps: PreloadDeps;
  private readonly strategies: NextTrackPreloadStrategy[] = [
    new SongCacheDownloadPreloadStrategy(),
    new PlayerStandbyPreloadStrategy(),
    new StreamWarmupPreloadStrategy()
  ];
  private readonly handles: Map<string, PreloadHandle> = new Map<string, PreloadHandle>();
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
    if (context.phase !== 'playing') {
      return;
    }
    if (context.remainingMs > NEXT_PRELOAD_REMAINING_MS || this.deps.isComplete(next)) {
      this.cancelHandles(false);
      this.standbyFailed = false;
      return;
    }
    if (context.remainingMs <= 0) {
      return;
    }
    for (const strategy of this.strategies) {
      if (!this.handles.has(strategy.name) && !(strategy.name === 'standby' && this.standbyFailed) &&
        strategy.canApply(context, this.deps)) {
        this.handles.set(strategy.name, strategy.start(context, this.deps));
        Logger.debug('NextTrackPreloadCoordinator', `started strategy=${strategy.name} songId=${next}`);
      }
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
    this.cancelHandles(true, keepDownloadFor);
    this.handles.clear();
    this.nextSongId = '';
    this.standbyFailed = false;
  }

  onEndpointChanged(): void {
    this.cancelHandles(false);
    this.standbyFailed = false;
  }

  handleStandbyPrepareFailed(resource: StreamResource): void {
    if (this.handles.get('standby')?.streamResource === resource) {
      this.handles.delete('standby');
      this.standbyFailed = true;
    }
  }

  private cancelHandles(includeDownloads: boolean, keepDownloadFor: string = ''): void {
    for (const strategy of this.strategies) {
      const handle: PreloadHandle | undefined = this.handles.get(strategy.name);
      if (handle !== undefined && (handle.kind !== 'download' || (includeDownloads && handle.songId !== keepDownloadFor))) {
        strategy.cancel(handle, this.deps);
        this.handles.delete(strategy.name);
      }
    }
  }
}
