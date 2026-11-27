import { SongCache } from '../../cache/SongCache';
import { Logger } from '../../common/Logger';
import { StreamResource } from '../../network/media/StreamResource';
import { EndpointRouter } from '../../network/routing/EndpointRouter';
import { AudioRenderSinkListener, PlaySinkPhase } from './AudioRenderSink';
import { PipelineMetrics } from './PipelineMetrics';
import { PlaybackRecovery } from './PlaybackRecovery';
import { PlayerSlot } from './PlayerSlot';
import { StandbyPlayer } from './StandbyPlayer';

export interface PipelineOrchestratorCallbacks {
  onEnterBuffering(frozenPositionMs: number): void;
  onExitBuffering(): void;
  onPhaseChanged(phase: PlaySinkPhase): void;
  onPositionChanged(positionMs: number): void;
  onSeekCompleted(positionMs: number): void;
  onDurationChanged(durationMs: number): void;
  onCompleted(): void;
  onError(message: string): void;
}

export class PipelineOrchestrator implements AudioRenderSinkListener {
  private callbacks: PipelineOrchestratorCallbacks | null = null;
  private active: PlayerSlot = new PlayerSlot();
  private readonly standby: StandbyPlayer = new StandbyPlayer();
  private readonly recovery: PlaybackRecovery = new PlaybackRecovery();
  private generation: number = 0;
  private wantsPlay: boolean = false;
  private allowLocal: boolean = true;
  private failedPosition: number | null = null;
  private released: boolean = false;

  constructor() {
    this.active.sink.setListener(this);
  }

  setCallbacks(callbacks: PipelineOrchestratorCallbacks | null): void {
    this.callbacks = callbacks;
  }

  setStandbyPrepareFailedCallback(callback: ((resource: StreamResource) => void) | null): void {
    this.standby.setFailureCallback(callback);
  }

  initialize(): Promise<void> {
    return this.active.sink.initialize();
  }

  async release(): Promise<void> {
    this.released = true;
    this.callbacks = null;
    this.standby.setFailureCallback(null);
    this.invalidateActive();
    await Promise.all([this.active.release(), this.standby.cancel()]);
  }

  getActiveStreamResource(): StreamResource | null {
    return this.active.streamResource;
  }

  async startTrack(resource: StreamResource, durationMs: number, autoPlay: boolean, positionMs: number): Promise<void> {
    const retiring: Promise<void> =
      this.active.streamResource === null ? Promise.resolve() : this.cancel();
    const generation: number = ++this.generation;
    await retiring;
    if (this.released || generation !== this.generation) {
      resource.cancelToken.cancel();
      return;
    }
    this.active.streamResource = resource;
    this.active.durationHint = durationMs;
    this.wantsPlay = autoPlay;
    this.allowLocal = true;
    await this.openActive(positionMs);
    PipelineMetrics.recordTrackStart();
  }

  cancel(): Promise<void> {
    this.invalidateActive();
    this.active.clearStream();
    return this.active.sink.stop();
  }

  prepareStandby(resource: StreamResource, durationMs: number): Promise<void> {
    if (this.released) {
      resource.cancelToken.cancel();
      return Promise.resolve();
    }
    return this.standby.prepare(resource, durationMs);
  }

  cancelStandby(resource?: StreamResource): Promise<void> {
    return this.standby.cancel(resource);
  }

  async promoteStandbyToActive(songId: string, autoPlay: boolean): Promise<boolean> {
    const slot: PlayerSlot | null = this.standby.takeReady(songId);
    if (slot === null) {
      return false;
    }
    const previous: PlayerSlot = this.active;
    this.invalidateActive();
    const generation: number = this.generation;
    this.active = slot;
    this.wantsPlay = autoPlay;
    this.allowLocal = true;
    slot.sink.setListener(this);
    await previous.release();
    if (generation !== this.generation) {
      return false;
    }
    if (this.wantsPlay) {
      await slot.sink.setPlaying(true);
    } else {
      this.onPhaseChanged('paused');
    }
    PipelineMetrics.recordTrackStart();
    return true;
  }

  async onNetworkPathChanged(): Promise<void> {
    void this.standby.cancel();
    if (this.active.streamResource?.isCurrent() && !this.active.isOnCurrentEndpoint()) {
      const positionMs: number = this.resumePositionMs();
      this.beginRecovery(positionMs);
      await this.openActive(positionMs);
      PipelineMetrics.recordMigrate();
    }
  }

  async seek(positionMs: number): Promise<void> {
    if (this.active.streamResource === null) {
      return;
    }
    if (this.recovery.active || !this.active.sink.seek(positionMs)) {
      this.beginRecovery(positionMs);
      await this.openActive(positionMs);
    }
    PipelineMetrics.recordSeek();
  }

  async play(): Promise<void> {
    if (this.active.streamResource === null) {
      return;
    }
    this.wantsPlay = true;
    const phase: PlaySinkPhase = this.getPhase();
    if (phase === 'loading' || phase === 'playing' || phase === 'paused') {
      await this.active.sink.setPlaying(true);
    } else {
      const positionMs: number = this.resumePositionMs();
      this.beginRecovery(positionMs);
      await this.openActive(positionMs);
    }
  }

  pause(): Promise<void> {
    this.wantsPlay = false;
    return this.active.sink.setPlaying(false);
  }

  isPlaybackRequested(includeFailed: boolean = false): boolean {
    return this.wantsPlay && this.active.streamResource !== null &&
      (includeFailed || this.recovery.active || this.failedPosition === null);
  }

  getPositionMs(): number {
    return this.recovery.active ? this.recovery.positionMs : this.failedPosition ?? this.active.sink.getPositionMs();
  }

  getDurationMs(): number {
    const native: number = this.active.sink.getDurationMs();
    return native > 0 ? native : this.active.durationHint;
  }

  getPhase(): PlaySinkPhase {
    return this.failedPosition !== null && !this.recovery.active ? 'error' : this.active.sink.getPhase();
  }

  isBuffering(): boolean {
    return this.recovery.active;
  }

  onPhaseChanged(phase: PlaySinkPhase): void {
    if (phase === 'error' || this.active.streamResource === null) {
      return;
    }
    if (this.recovery.active && (phase === 'playing' || phase === 'paused')) {
      this.failedPosition = null;
      this.endRecovery();
    }
    this.callbacks?.onPhaseChanged(phase);
  }

  onPositionChanged(positionMs: number): void {
    if (!this.recovery.active) {
      this.callbacks?.onPositionChanged(positionMs);
    }
  }

  onSeekCompleted(positionMs: number): void {
    if (!this.recovery.active) {
      this.callbacks?.onSeekCompleted(positionMs);
    }
  }

  onDurationChanged(durationMs: number): void {
    this.callbacks?.onDurationChanged(durationMs);
  }

  onCompleted(): void {
    this.callbacks?.onCompleted();
  }

  onError(error: Error): void {
    const resource: StreamResource | null = this.active.streamResource;
    if (resource === null || !resource.isCurrent()) {
      return;
    }
    const generation: number = this.generation;
    const localPath: string | null = this.active.localPath;
    if (localPath !== null && this.allowLocal) {
      this.allowLocal = false;
      void this.fallbackFromLocal(resource, localPath, error, generation);
      return;
    }
    if (this.active.isStreamingFrom('local')) {
      EndpointRouter.handBackToRemote('stream_fallback');
      void this.onNetworkPathChanged();
      return;
    }
    if (!this.recovery.schedule((): void => {
      if (generation === this.generation) {
        void this.openActive(this.recovery.positionMs);
      }
    })) {
      this.failedPosition = this.resumePositionMs();
      this.endRecovery();
      this.callbacks?.onError(error.message);
    }
  }

  private async openActive(positionMs: number): Promise<void> {
    const generation: number = ++this.generation;
    const slot: PlayerSlot = this.active;
    const autoPlay: boolean = this.wantsPlay;
    try {
      await slot.open(positionMs, autoPlay, this.allowLocal);
      if (generation === this.generation && autoPlay !== this.wantsPlay) {
        await slot.sink.setPlaying(this.wantsPlay);
      }
    } catch (err) {
      if (generation === this.generation) {
        this.onError(err as Error);
      }
    }
  }

  private async fallbackFromLocal(resource: StreamResource, localPath: string, error: Error,
    generation: number): Promise<void> {
    const positionMs: number = this.resumePositionMs();
    if (!this.recovery.active) {
      this.beginRecovery(positionMs);
    }
    if (SongCache.shouldInvalidateLocalCache(localPath, error)) {
      try {
        await SongCache.removeEntry(resource.songId);
      } catch (err) {
        Logger.warn('PipelineOrchestrator', `cache removal failed: ${(err as Error).message}`);
      }
    }
    if (generation === this.generation) {
      await this.openActive(positionMs);
    }
  }

  private beginRecovery(positionMs: number): void {
    this.recovery.begin(positionMs);
    this.callbacks?.onEnterBuffering(positionMs);
  }

  private resumePositionMs(): number {
    return this.recovery.active ? this.recovery.positionMs : this.failedPosition ?? this.active.sink.getResumePositionMs();
  }

  private endRecovery(): void {
    if (this.recovery.active) {
      this.recovery.clear();
      this.callbacks?.onExitBuffering();
    }
  }

  private invalidateActive(): void {
    this.generation++;
    this.recovery.clear();
    this.wantsPlay = false;
    this.failedPosition = null;
  }
}
