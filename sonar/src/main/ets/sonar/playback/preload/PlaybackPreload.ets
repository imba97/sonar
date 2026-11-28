import { Song } from '../../api/SubsonicTypes';
import { SavedAuth } from '../../auth/AuthStore';
import { SongCache } from '../../cache/SongCache';
import { StreamResource } from '../../network/media/StreamResource';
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
  player: PipelineOrchestrator, presentation: PlaybackPresentation): void {
  if (presentation.buffering) {
    return;
  }
  const song: Song | null = queue.current();
  const next: Song | null = song === null ? null : queue.at(queue.next(false).index);
  if (song === null || next === null) {
    preload.reset(song?.id ?? '');
    return;
  }
  const remainingMs: number = resolvePreloadRemainingMs(presentation.positionMs(), player.getDurationMs(),
    presentation.snapshot.display.track?.durationMs ?? 0, song.duration);
  preload.onProgressTick({
    currentSongId: song.id,
    nextSong: next,
    remainingMs,
    phase: presentation.phase
  });
}

export async function openSelectedPlayback(player: PipelineOrchestrator, songId: string, auth: SavedAuth,
  durationMs: number, autoPlay: boolean, startMs: number, selection?: CancelToken): Promise<void> {
  if (selection?.isCancelled) {
    return;
  }
  if (startMs === 0 && SongCache.resolveLocalPath(songId) === null &&
    await player.promoteStandbyToActive(songId, autoPlay)) {
    return;
  }
  await player.startTrack(new StreamResource(songId, auth), durationMs, autoPlay, startMs, selection);
}
