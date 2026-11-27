import { Song } from '../api/SubsonicTypes';
import { Logger } from '../common/Logger';
import { SongCache } from '../cache/SongCache';
import { MediaResourceService } from '../network/media/MediaResourceService';
import { EndpointChangeEvent } from '../network/routing/EndpointTypes';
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
  private readonly reporting: PlaybackReporting;
  private readonly preload: NextTrackPreloadCoordinator;
  private readonly completed: (generation: number) => void;
  private lastPositionUpdate: number = 0;
  private generation: number = 0;
  private preparing: boolean = false;

  constructor(queue: PlaybackQueue, player: PipelineOrchestrator, presentation: PlaybackPresentation,
    reporting: PlaybackReporting, completed: (generation: number) => void) {
    this.queue = queue;
    this.player = player;
    this.presentation = presentation;
    this.reporting = reporting;
    this.completed = completed;
    this.preload = new NextTrackPreloadCoordinator({
      orchestrator: player,
      openStream: (id: string) => MediaResourceService.openStream(id),
      enqueueDownload: (id: string): void => { void SongCache.enqueueDownload(id); },
      isComplete: (id: string): boolean => SongCache.isComplete(id),
      shouldAutoCacheNow: (): boolean => SongCache.shouldAutoCacheNow(),
      isStandbyCapable: (): boolean => PreloadDeviceCapability.isStandbyCapable(),
      onStandbyPrepareFailed: (songId: string): void => { this.preload.handleStandbyPrepareFailed(songId); }
    });
  }

  async initialize(): Promise<void> {
    this.player.setCallbacks(this);
    this.player.setStandbyPrepareFailedCallback((songId: string): void => {
      this.preload.handleStandbyPrepareFailed(songId);
    });
    await this.player.initialize();
    await PreloadDeviceCapability.probe();
  }

  async prepare(track: NowPlayingTrack | null): Promise<void> {
    this.generation++;
    this.preparing = true;
    this.finishTrack();
    this.reporting.stopHeartbeat();
    if (track !== null) {
      this.presentation.showPreview(track);
    }
    const activeId: string = this.player.getActiveStreamResource()?.songId ?? '';
    if (activeId.length > 0) {
      SongCache.cancelActiveDownload(activeId);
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

  async startSelected(): Promise<void> {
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
      const promoted: boolean = !isLocal && this.player.isStandbyReady(song.id) &&
        await this.player.promoteStandbyToActive(true);
      if (!promoted) {
        await this.player.startTrack(MediaResourceService.openStream(song.id), track.durationMs, true);
      }
      if (this.player.getPhase() !== 'error' && SongCache.shouldAutoCacheNow() && !SongCache.isComplete(song.id)) {
        void SongCache.enqueueDownload(song.id);
      }
    } catch (err) {
      this.onError(`play failed: ${(err as Error).message}`);
    } finally {
      this.preload.reset();
    }
  }

  async play(): Promise<void> {
    const sink: PlaySinkPhase = this.player.getPhase();
    if (sink === 'playing' || this.player.getActiveStreamResource() === null) {
      return;
    }
    if (sink === 'error' || sink === 'loading') {
      await this.player.resumeAfterError();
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
    return this.presentation.phase === 'playing' || this.player.getPhase() === 'playing';
  }

  hasStream(): boolean {
    return this.player.getActiveStreamResource() !== null;
  }

  isCurrent(generation: number): boolean {
    return generation === this.generation && this.hasStream();
  }

  async seek(positionMs: number): Promise<void> {
    const track: NowPlayingTrack | null = this.presentation.snapshot.track;
    if (track === null || !Number.isFinite(positionMs)) {
      return;
    }
    const duration: number = track.durationMs > 0 ? track.durationMs : this.player.getDurationMs();
    const safe: number = Math.max(0, duration > 0 ? Math.min(positionMs, duration) : positionMs);
    await this.player.seek(safe);
    this.presentation.updateFrozenPosition(safe);
    this.presentation.publish();
    this.evaluatePreload();
  }

  async onNetworkPathChanged(event: EndpointChangeEvent): Promise<void> {
    if (this.hasStream() && this.presentation.phase !== 'idle') {
      await this.player.onNetworkPathChanged(event);
      this.preload.onEndpointChanged();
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
      await BackgroundPlayback.release();
    }
  }

  onPhaseChanged(sink: PlaySinkPhase): void {
    if (this.preparing || !this.hasStream()) {
      return;
    }
    if (sink === 'error') {
      this.onError('player error');
      return;
    }
    const phase: PlaybackPhase = PlaybackPresentation.fromSink(sink);
    if (this.presentation.buffering && phase !== 'playing') {
      return;
    }
    if (phase === 'loading' && this.presentation.phase === 'playing') {
      return;
    }
    this.presentation.phase = phase === 'idle' && this.queue.current() !== null ? 'paused' : phase;
    this.presentation.publish();
    if (phase === 'playing') {
      this.reporting.onPlaying((): number => this.presentation.positionMs());
    } else if (phase !== 'loading') {
      this.reporting.stopHeartbeat();
    }
    BackgroundPlayback.sync(this.presentation.snapshot);
  }

  onEnterBuffering(positionMs: number): void {
    if (!this.preparing) {
      this.reporting.stopHeartbeat();
      this.presentation.enterBuffering(positionMs);
    }
  }

  onExitBuffering(): void {
    this.presentation.buffering = false;
    this.presentation.publish();
  }

  onPositionChanged(_positionMs: number): void {
    const now: number = Date.now();
    if (!this.preparing && !this.presentation.buffering &&
      now - this.lastPositionUpdate >= POSITION_PUBLISH_MS) {
      this.lastPositionUpdate = now;
      this.presentation.publish();
      this.evaluatePreload();
    }
  }

  onDurationChanged(_durationMs: number): void {
    if (!this.preparing) {
      this.presentation.publish();
      this.evaluatePreload();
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
    this.reporting.stopHeartbeat();
    if (this.player.isBuffering()) {
      this.presentation.enterBuffering(this.presentation.positionMs());
    } else {
      this.presentation.phase = 'error';
      this.presentation.buffering = false;
      this.presentation.publish();
    }
    BackgroundPlayback.sync(this.presentation.snapshot);
  }

  getAuthoritativePositionMs(): number {
    return this.presentation.positionMs();
  }

  getCurrentPhase(): string {
    return this.presentation.snapshot.phase;
  }

  private finishTrack(): void {
    void this.reporting.complete(this.presentation.positionMs(), this.player.getDurationMs());
  }

  private evaluatePreload(): void {
    const song: Song | null = this.queue.current();
    const next: Song | null = this.queue.at(this.queue.next(false).index);
    if (song === null || next === null) {
      return;
    }
    const timing = resolvePreloadRemainingMs(this.presentation.positionMs(), this.player.getDurationMs(),
      this.presentation.snapshot.track?.durationMs ?? 0, song.duration);
    this.preload.onProgressTick({
      currentSongId: song.id,
      nextSong: next,
      remainingMs: timing.remainingMs,
      durationMs: timing.durationMs,
      phase: this.presentation.phase,
      endpoint: EndpointRouter.getActiveEndpoint()
    });
  }
}
