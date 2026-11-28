import { Song } from '../api/SubsonicTypes';
import { SavedAuth } from '../auth/AuthStore';
import { Logger } from '../common/Logger';
import { SongCache } from '../cache/SongCache';
import { StreamResource } from '../network/media/StreamResource';
import { BackgroundPlayback } from './BackgroundPlayback';
import { PlaybackQueue } from './PlaybackQueue';
import { PlaybackPresentation } from './PlaybackPresentation';
import { PlaybackReporting } from './PlaybackReporting';
import { buildNowPlayingTrack, NowPlayingTrack, PlaybackPhase } from './PlaybackSnapshot';
import { PipelineOrchestrator } from './pipeline/PipelineOrchestrator';
import { PipelineOrchestratorCallbacks, PlaySinkPhase } from './pipeline/PlaybackPipelineEvents';
import { PlaybackPipeline } from './pipeline/PlaybackPipeline';
import { NextTrackPreloadCoordinator } from './preload/NextTrackPreloadCoordinator';
import { createPlaybackPreload, refreshPlaybackPreload } from './preload/PlaybackPreload';
import { PreloadDeviceCapability } from './preload/PreloadDeviceCapability';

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
  private cachePending: boolean = false;

  constructor(queue: PlaybackQueue, player: PipelineOrchestrator, presentation: PlaybackPresentation,
    auth: SavedAuth, completed: (generation: number) => void) {
    this.queue = queue;
    this.player = player;
    this.presentation = presentation;
    this.auth = auth;
    this.reporting = new PlaybackReporting(auth);
    this.completed = completed;
    this.preload = createPlaybackPreload(player, auth);
  }

  async initialize(): Promise<void> {
    this.player.setCallbacks(this);
    this.player.setStandbyPrepareFailedCallback((resource: StreamResource): void => {
      this.preload.handleStandbyPrepareFailed(resource);
    });
    await this.player.initialize();
    await PreloadDeviceCapability.probe();
  }

  async prepare(track: NowPlayingTrack | null, autoPlay: boolean = true): Promise<void> {
    this.generation++;
    this.preparing = true;
    this.preload.retainForSelection(track?.id ?? '');
    this.finishTrack();
    this.reporting.stopPlaying();
    if (track !== null) {
      this.presentation.showPreview(track, autoPlay);
    }
    const activeId: string = this.player.getActiveStreamResource()?.songId ?? '';
    if (activeId.length > 0 && activeId !== track?.id) {
      SongCache.cancelAutomaticDownload(activeId);
    }
    try {
      await this.player.cancel();
    } catch (err) {
      this.preparing = false;
      this.presentation.clearPreview();
      this.presentation.phase = PlaybackPresentation.fromSink(this.player.getPhase());
      this.presentation.publish();
      if (this.isPlaybackRequested()) {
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
      SongCache.unpin();
      this.preload.reset();
      this.presentation.reset();
      return;
    }
    const track: NowPlayingTrack = buildNowPlayingTrack(song, this.queue.fallbackCoverArtAt(this.queue.currentIndex));
    this.presentation.beginTrack(autoPlay);
    this.lastPositionUpdate = 0;
    PlaybackPipeline.onTrackStarted(song.id);
    // The same song may already be downloading as the next track.
    SongCache.cancelAutomaticDownload(song.id);
    SongCache.pin(song.id);
    this.reporting.bindSong(song);
    this.cachePending = true;
    try {
      const isLocal: boolean = SongCache.resolveLocalPath(song.id) !== null;
      const startMs: number = this.queue.resumePositionMs;
      const promoted: boolean = !isLocal && startMs === 0 && await this.player.promoteStandbyToActive(song.id, autoPlay);
      if (!promoted) {
        await this.player.startTrack(new StreamResource(song.id, this.auth), track.durationMs, autoPlay, startMs);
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
    if (sink === 'completed') {
      this.generation++;
      this.reporting.restart();
    }
    if (sink === 'paused' || this.presentation.phase === 'paused') {
      this.presentation.phase = 'loading';
    }
    const starting: Promise<void> = this.player.play();
    this.presentation.publish();
    await starting;
    if (sink !== 'completed') {
      this.reporting.nowPlaying(this.presentation.positionMs());
    }
  }

  async pause(): Promise<void> {
    await this.player.pause();
  }

  isPlaybackRequested(): boolean {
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

  get trackGeneration(): number { return this.generation; }

  async seek(positionMs: number, generation?: number): Promise<void> {
    if (generation !== undefined && (generation !== this.generation || !this.presentation.snapshot.display.canSeek())) {
      return;
    }
    const track: NowPlayingTrack | null = this.presentation.snapshot.display.track;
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
    if (phase === 'paused') {
      this.queue.updatePosition(this.player.getResumePositionMs(), true);
    }
    this.presentation.publish();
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
    if (this.reporting.onPositionChanged(positionMs) && this.cachePending) {
      this.cachePending = false;
      SongCache.enqueueAutoDownload(this.player.getActiveStreamResource()?.songId ?? '');
    }
    const now: number = Date.now();
    if (now - this.lastPositionUpdate >= POSITION_PUBLISH_MS) {
      this.lastPositionUpdate = now;
      if (this.presentation.phase === 'playing') {
        this.queue.updatePosition(positionMs);
      }
      this.presentation.publish();
      this.refreshPreload();
    }
  }

  onSeekCompleted(positionMs: number): void {
    if (!this.preparing) {
      this.reporting.onSeekCompleted(positionMs);
      this.queue.updatePosition(positionMs, true);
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
      this.finishTrack();
      this.queue.updatePosition(0, true);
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
  }

  private finishTrack(): void {
    void this.reporting.complete(this.player.getDurationMs());
  }

  refreshPreload(): void {
    if (!this.preparing && this.hasStream()) {
      refreshPlaybackPreload(this.preload, this.queue, this.player, this.presentation);
    }
  }
}
