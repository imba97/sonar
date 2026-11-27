import { SavedAuth } from '../../auth/AuthStore';
import { SongCache } from '../../cache/SongCache';
import { StreamResource } from '../../network/media/StreamResource';
import { PipelineOrchestrator } from '../pipeline/PipelineOrchestrator';
import { NextTrackPreloadCoordinator } from './NextTrackPreloadCoordinator';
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
