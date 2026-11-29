import { Song } from '../../api/SubsonicTypes';
import { SavedAuth } from '../../auth/AuthStore';
import { SongCache } from '../../cache/SongCache';
import { StreamResource } from '../../network/media/StreamResource';
import { EndpointRouter } from '../../network/routing/EndpointRouter';
import { CancelToken } from '../../network/transport/CancelToken';
import { PlaybackPresentation } from '../PlaybackPresentation';
import { PlaybackQueue } from '../PlaybackQueue';
import { PipelineOrchestrator } from '../pipeline/PipelineOrchestrator';
import { NextTrackPreloadCoordinator } from './NextTrackPreloadCoordinator';
import { resolvePreloadRemainingMs } from './NextTrackPreloadTypes';
import { PreloadDeviceCapability } from './PreloadDeviceCapability';

export function createPlaybackPreload(player: PipelineOrchestrator, auth: SavedAuth): NextTrackPreloadCoordinator {
  return new NextTrackPreloadCoordinator({
    openStream: (id: string) => new StreamResource(id, auth),
    prepareStandby: (resource: StreamResource, durationMs: number): void => {
      void player.prepareStandby(resource, durationMs);
    },
    cancelStandby: (resource: StreamResource): void => { void player.cancelStandby(resource); },
    enqueueDownload: (id: string): void => SongCache.enqueueAutoDownload(id),
    cancelDownload: (id: string): void => SongCache.cancelAutomaticDownload(id),
    isComplete: (id: string): boolean => SongCache.isComplete(id),
    shouldAutoCacheNow: (): boolean => SongCache.shouldAutoCacheNow(),
    isStandbyCapable: (): boolean => PreloadDeviceCapability.isStandbyCapable()
  });
}

export function refreshPlaybackPreload(preload: NextTrackPreloadCoordinator, queue: PlaybackQueue,
  player: PipelineOrchestrator, presentation: PlaybackPresentation, auth: SavedAuth): void {
  if (presentation.buffering) {
    return;
  }
  const song: Song | null = queue.current();
  if (song === null) {
    preload.reset();
    return;
  }
  const remainingMs: number = resolvePreloadRemainingMs(presentation.positionMs(), player.getDurationMs(),
    presentation.snapshot.display.track?.durationMs ?? 0, song.duration);
  if (presentation.phase === 'playing') {
    EndpointRouter.measureForNextTrack(auth, remainingMs);
  }
  const nextIndex: number = queue.next(false).index;
  const next: Song | null = queue.isLocalOnlyAt(nextIndex) ? null : queue.at(nextIndex);
  if (next === null) {
    preload.reset(song.id);
    return;
  }
  preload.onProgressTick({
    currentSongId: song.id,
    nextSong: next,
    remainingMs,
    phase: presentation.phase
  });
}

export async function openSelectedPlayback(player: PipelineOrchestrator, songId: string, auth: SavedAuth,
  durationMs: number, autoPlay: boolean, startMs: number, selection?: CancelToken, localOnly: boolean = false): Promise<void> {
  if (selection?.isCancelled) {
    return;
  }
  EndpointRouter.beginPlaybackTrack(auth);
  if (!localOnly && startMs === 0 && SongCache.resolveLocalPath(songId) === null &&
    await player.promoteStandbyToActive(songId, autoPlay)) {
    return;
  }
  await player.startTrack(new StreamResource(songId, auth, localOnly), durationMs, autoPlay, startMs, selection);
}
