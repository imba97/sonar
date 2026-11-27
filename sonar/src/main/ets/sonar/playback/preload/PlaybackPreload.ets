import { Song } from '../../api/SubsonicTypes';
import { SavedAuth } from '../../auth/AuthStore';
import { SongCache } from '../../cache/SongCache';
import { StreamResource } from '../../network/media/StreamResource';
import { EndpointRouter } from '../../network/routing/EndpointRouter';
import { PlaybackPresentation } from '../PlaybackPresentation';
import { PlaybackQueue } from '../PlaybackQueue';
import { PipelineOrchestrator } from '../pipeline/PipelineOrchestrator';
import { NextTrackPreloadCoordinator } from './NextTrackPreloadCoordinator';
import { resolvePreloadRemainingMs } from './NextTrackPreloadTypes';
import { PreloadDeviceCapability } from './PreloadDeviceCapability';

export function createPlaybackPreload(player: PipelineOrchestrator, auth: SavedAuth): NextTrackPreloadCoordinator {
  return new NextTrackPreloadCoordinator({
    orchestrator: player,
    openStream: (id: string) => new StreamResource(id, auth),
    enqueueDownload: (id: string): void => SongCache.enqueueAutoDownload(id),
    cancelDownload: (id: string): void => SongCache.cancelAutomaticDownload(id),
    isComplete: (id: string): boolean => SongCache.isComplete(id),
    shouldAutoCacheNow: (): boolean => SongCache.shouldAutoCacheNow(),
    isStandbyCapable: (): boolean => PreloadDeviceCapability.isStandbyCapable()
  });
}

export function refreshPlaybackPreload(preload: NextTrackPreloadCoordinator, queue: PlaybackQueue,
  player: PipelineOrchestrator, presentation: PlaybackPresentation): void {
  const song: Song | null = queue.current();
  const next: Song | null = song === null ? null : queue.at(queue.next(false).index);
  if (song === null || next === null) {
    return;
  }
  const remainingMs: number = resolvePreloadRemainingMs(presentation.positionMs(), player.getDurationMs(),
    presentation.snapshot.track?.durationMs ?? 0, song.duration);
  preload.onProgressTick({
    currentSongId: song.id,
    nextSong: next,
    remainingMs,
    phase: presentation.phase,
    endpoint: EndpointRouter.getActiveEndpoint()
  });
}
