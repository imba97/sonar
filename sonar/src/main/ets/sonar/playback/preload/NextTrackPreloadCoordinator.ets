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
    if (context.phase !== 'playing') {
      return;
    }
    const next: string = context.nextSong.id;
    if (next !== this.nextSongId) {
      this.reset();
      this.nextSongId = next;
    }
    if (context.remainingMs > NEXT_PRELOAD_REMAINING_MS || this.deps.isComplete(next)) {
      this.cancelStreaming();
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

  reset(): void {
    this.cancelStreaming();
    this.handles.clear();
    this.nextSongId = '';
    this.standbyFailed = false;
  }

  onEndpointChanged(): void {
    this.cancelStreaming();
    this.standbyFailed = false;
  }

  handleStandbyPrepareFailed(resource: StreamResource): void {
    if (this.handles.get('standby')?.streamResource === resource) {
      this.handles.delete('standby');
      this.standbyFailed = true;
    }
  }

  private cancelStreaming(): void {
    for (const strategy of this.strategies) {
      const handle: PreloadHandle | undefined = this.handles.get(strategy.name);
      if (handle !== undefined && handle.kind !== 'download') {
        strategy.cancel(handle, this.deps);
        this.handles.delete(strategy.name);
      }
    }
  }
}
