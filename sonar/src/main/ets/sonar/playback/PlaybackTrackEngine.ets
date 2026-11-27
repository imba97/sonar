import { Song } from '../api/SubsonicTypes';
import { SavedAuth } from '../auth/AuthStore';
import { Logger } from '../common/Logger';
import { SongCache } from '../cache/SongCache';
import { StreamResource } from '../network/media/StreamResource';
import { EndpointRouter } from '../network/routing/EndpointRouter';
import { BackgroundPlayback } from './BackgroundPlayback';
import { PlaybackQueue } from './PlaybackQueue';
import { PlaybackPresentation } from './PlaybackPresentation';
import { PlaybackReporting } from './PlaybackReporting';
import { buildNowPlayingTrack, NowPlayingTrack, PlaybackPhase } from './PlaybackSnapshot';
import { PlaySinkPhase } from './pipeline/AudioRenderSink';
import { PipelineOrchestrator, PipelineOrchestratorCallbacks } from './pipeline/PipelineOrchestrator';
import { PlaybackPipeline } from './pipeline/PlaybackPipeline';
import { NextTrackPreloadCoordinator } from './preload/NextTrackPreloadCoordinator';
import { PreloadDeviceCapability } from './preload/PreloadDeviceCapability';
import { resolvePreloadRemainingMs } from './preload/NextTrackPreloadTypes';

const POSITION_PUBLISH_MS: number = 1000;

export class PlaybackTrackEngine implements PipelineOrchestratorCallbacks {
  private readonly queue: PlaybackQueue;
  private readonly player: PipelineOrchestrator;
  private readonly presentation: PlaybackPresentation;
  private readonly auth: SavedAuth;
  private readonly reporting: PlaybackReporting;
  private readonly preload: NextTrackPreloadCoordinator;
  private readonly completed: (generation: number) => void;
  private lastPositionUpdate: number = 0;
  private generation: number = 0;
  private preparing: boolean = false;

  constructor(queue: PlaybackQueue, player: PipelineOrchestrator, presentation: PlaybackPresentation,
    auth: SavedAuth, completed: (generation: number) => void) {
    this.queue = queue;
    this.player = player;
    this.presentation = presentation;
    this.auth = auth;
    this.reporting = new PlaybackReporting(auth);
    this.completed = completed;
    this.preload = new NextTrackPreloadCoordinator({
      orchestrator: player,
      openStream: (id: string) => new StreamResource(id, auth),
      enqueueDownload: (id: string): void => SongCache.enqueueAutoDownload(id),
      cancelDownload: (id: string): void => SongCache.cancelAutomaticDownload(id),
      isComplete: (id: string): boolean => SongCache.isComplete(id),
      shouldAutoCacheNow: (): boolean => SongCache.shouldAutoCacheNow(),
      isStandbyCapable: (): boolean => PreloadDeviceCapability.isStandbyCapable()
    });
  }

  async initialize(): Promise<void> {
    this.player.setCallbacks(this);
    this.player.setStandbyPrepareFailedCallback((resource: StreamResource): void => {
      this.preload.handleStandbyPrepareFailed(resource);
    });
    await this.player.initialize();
    await PreloadDeviceCapability.probe();
  }

  async prepare(track: NowPlayingTrack | null): Promise<void> {
    this.generation++;
    this.preparing = true;
    this.preload.retainForSelection(track?.id ?? '');
    this.finishTrack();
    this.reporting.stopPlaying();
    if (track !== null) {
      this.presentation.showPreview(track);
    }
    const activeId: string = this.player.getActiveStreamResource()?.songId ?? '';
    if (activeId.length > 0 && activeId !== track?.id) {
      SongCache.cancelAutomaticDownload(activeId);
    }
    SongCache.unpin();
    try {
      await this.player.cancel();
    } catch (err) {
      this.preparing = false;
      this.presentation.clearPreview();
      this.presentation.phase = PlaybackPresentation.fromSink(this.player.getPhase());
      this.presentation.publish();
      if (this.isPlaying()) {
        this.reporting.onPlaying((): number => this.presentation.positionMs());
      }
      throw err as Error;
    }
    this.reporting.clear();
    this.presentation.buffering = false;
    PlaybackPipeline.onTrackStopped();
  }

  async startSelected(autoPlay: boolean = true): Promise<void> {
    this.preparing = false;
    const song: Song | null = this.queue.current();
    if (song === null) {
      this.preload.reset();
      this.presentation.reset();
      BackgroundPlayback.sync(this.presentation.snapshot);
      return;
    }
    const track: NowPlayingTrack = buildNowPlayingTrack(song, this.queue.albumCoverArtId);
    this.presentation.clearPreview();
    this.presentation.phase = 'loading';
    this.presentation.updateFrozenPosition(0);
    this.presentation.publish();
    this.lastPositionUpdate = 0;
    PlaybackPipeline.onTrackStarted(song.id);
    SongCache.pin(song.id);
    this.reporting.bindSong(song);
    try {
      const isLocal: boolean = SongCache.resolveLocalPath(song.id) !== null;
      const promoted: boolean = !isLocal && await this.player.promoteStandbyToActive(song.id, autoPlay);
      if (!promoted) {
        await this.player.startTrack(new StreamResource(song.id, this.auth), track.durationMs, autoPlay);
      }
      if (this.player.getPhase() !== 'error') {
        SongCache.enqueueAutoDownload(song.id);
      }
    } catch (err) {
      this.onError(`play failed: ${(err as Error).message}`);
    } finally {
      this.preload.finishSelection(song.id);
    }
  }

  async play(): Promise<void> {
    const sink: PlaySinkPhase = this.player.getPhase();
    if (sink === 'playing' || this.player.getActiveStreamResource() === null) {
      return;
    }
    if (sink === 'paused' || this.presentation.phase === 'paused') {
      this.presentation.phase = 'loading';
      this.presentation.publish();
    }
    await this.player.play();
    this.reporting.nowPlaying(this.presentation.positionMs());
  }

  async pause(): Promise<void> {
    await this.player.pause();
  }

  isPlaying(): boolean {
    return this.player.isPlaybackRequested();
  }

  hasPlaybackIntent(): boolean {
    return this.player.isPlaybackRequested(true);
  }

  hasStream(): boolean {
    return this.player.getActiveStreamResource() !== null;
  }

  isCurrent(generation: number): boolean {
    return generation === this.generation && this.hasStream();
  }

  async seek(positionMs: number): Promise<void> {
    const track: NowPlayingTrack | null = this.presentation.snapshot.track;
    if (track === null || !this.hasStream() || !Number.isFinite(positionMs)) {
      return;
    }
    const duration: number = track.durationMs > 0 ? track.durationMs : this.player.getDurationMs();
    const safe: number = Math.max(0, duration > 0 ? Math.min(positionMs, duration) : positionMs);
    await this.player.seek(safe);
  }

  async onNetworkPathChanged(): Promise<void> {
    if (this.hasStream() && this.presentation.phase !== 'idle') {
      this.preload.onEndpointChanged();
      await this.player.onNetworkPathChanged();
    }
  }

  async release(reportCompletion: boolean): Promise<void> {
    this.generation++;
    this.player.setCallbacks(null);
    this.player.setStandbyPrepareFailedCallback(null);
    if (reportCompletion) {
      this.finishTrack();
    }
    this.reporting.clear();
    this.preload.reset();
    this.presentation.reset();
    PlaybackPipeline.onTrackStopped();
    try {
      await this.player.release();
    } finally {
      await Promise.all([BackgroundPlayback.release(), this.reporting.waitForHistory()]);
    }
  }

  onPhaseChanged(sink: PlaySinkPhase): void {
    if (this.preparing || !this.hasStream()) {
      return;
    }
    const phase: PlaybackPhase = PlaybackPresentation.fromSink(sink);
    if (phase === 'playing') {
      this.reporting.onPlaying((): number => this.presentation.positionMs());
    } else {
      this.reporting.stopPlaying();
    }
    if (this.presentation.buffering && phase !== 'playing') {
      return;
    }
    if (phase === 'loading' && this.presentation.phase === 'playing') {
      return;
    }
    this.presentation.phase = phase === 'idle' && this.queue.current() !== null ? 'paused' : phase;
    this.presentation.publish();
    BackgroundPlayback.sync(this.presentation.snapshot);
  }

  onEnterBuffering(positionMs: number): void {
    if (!this.preparing) {
      this.reporting.stopPlaying();
      this.presentation.enterBuffering(positionMs);
    }
  }

  onExitBuffering(): void {
    this.presentation.buffering = false;
    this.presentation.publish();
  }

  onPositionChanged(positionMs: number): void {
    if (this.preparing || this.presentation.buffering) {
      return;
    }
    this.reporting.onPositionChanged(positionMs);
    const now: number = Date.now();
    if (now - this.lastPositionUpdate >= POSITION_PUBLISH_MS) {
      this.lastPositionUpdate = now;
      this.presentation.publish();
      this.refreshPreload();
    }
  }

  onSeekCompleted(positionMs: number): void {
    if (!this.preparing) {
      this.reporting.onSeekCompleted(positionMs);
      this.lastPositionUpdate = Date.now();
      this.presentation.updateFrozenPosition(positionMs);
      this.presentation.publish();
      this.refreshPreload();
    }
  }

  onDurationChanged(_durationMs: number): void {
    if (!this.preparing) {
      this.presentation.publish();
      this.refreshPreload();
    }
  }

  onCompleted(): void {
    if (!this.preparing && this.hasStream()) {
      this.completed(this.generation);
    }
  }

  onError(message: string): void {
    Logger.warn('PlaybackTrackEngine', message);
    if (this.preparing) {
      return;
    }
    this.reporting.stopPlaying();
    if (this.player.isBuffering()) {
      this.presentation.enterBuffering(this.presentation.positionMs());
    } else {
      this.presentation.phase = 'error';
      this.presentation.buffering = false;
      this.presentation.publish();
    }
    BackgroundPlayback.sync(this.presentation.snapshot);
  }

  private finishTrack(): void {
    void this.reporting.complete(this.player.getDurationMs());
  }

  refreshPreload(): void {
    const song: Song | null = this.preparing || !this.hasStream() ? null : this.queue.current();
    const next: Song | null = song === null ? null : this.queue.at(this.queue.next(false).index);
    if (song === null || next === null) {
      return;
    }
    const remainingMs: number = resolvePreloadRemainingMs(this.presentation.positionMs(), this.player.getDurationMs(),
      this.presentation.snapshot.track?.durationMs ?? 0, song.duration);
    this.preload.onProgressTick({
      currentSongId: song.id,
      nextSong: next,
      remainingMs,
      phase: this.presentation.phase,
      endpoint: EndpointRouter.getActiveEndpoint()
    });
  }
}
