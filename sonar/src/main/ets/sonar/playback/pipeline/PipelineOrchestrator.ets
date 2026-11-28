import { StreamResource } from '../../network/media/StreamResource';
import { CancelToken } from '../../network/transport/CancelToken';
import { EndpointRouter } from '../../network/routing/EndpointRouter';
import { PipelineMetrics } from './PipelineMetrics';
import { AudioRenderSinkListener, HeldPlayback, PipelineOrchestratorCallbacks, PlaySinkPhase }
  from './PlaybackPipelineEvents';
import { isRetryablePlaybackError, PlaybackRecovery } from './PlaybackRecovery';
import { PlayerSlot } from './PlayerSlot';
import { RetiringPlayerSlots } from './RetiringPlayerSlots';
import { StandbyPlayer } from './StandbyPlayer';

export class PipelineOrchestrator implements AudioRenderSinkListener {
  private callbacks: PipelineOrchestratorCallbacks | null = null;
  private active: PlayerSlot = new PlayerSlot();
  private readonly standby: StandbyPlayer = new StandbyPlayer();
  private readonly recovery: PlaybackRecovery = new PlaybackRecovery();
  private readonly retiring: RetiringPlayerSlots = new RetiringPlayerSlots();
  private generation: number = 0;
  private wantsPlay: boolean = false;
  private allowLocal: boolean = true;
  private held: HeldPlayback | null = null;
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
    await Promise.all([this.active.release(), this.standby.cancel(), this.retiring.drain()]);
  }

  getActiveStreamResource(): StreamResource | null {
    return this.active.streamResource;
  }

  async startTrack(resource: StreamResource, durationMs: number, autoPlay: boolean, positionMs: number,
    selection?: CancelToken): Promise<void> {
    if (this.active.streamResource !== null) {
      this.cancel();
    }
    const generation: number = ++this.generation;
    void this.standby.cancel();
    await this.retiring.waitForCapacity(selection);
    if (this.released || generation !== this.generation || !resource.isCurrent() || selection?.isCancelled) {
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

  cancel(): void {
    this.invalidateActive();
    if (this.active.streamResource !== null) {
      this.active = this.retiring.handoff(this.active, new PlayerSlot(), this);
    }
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
    const slot: PlayerSlot | null = this.standby.takeForPlayback(songId);
    if (slot === null) {
      return false;
    }
    this.invalidateActive();
    this.active = this.retiring.handoff(this.active, slot, this);
    this.wantsPlay = autoPlay;
    this.allowLocal = true;
    if (this.wantsPlay) {
      await slot.sink.setPlaying(true);
    } else if (slot.sink.getPhase() === 'paused') {
      this.onPhaseChanged('paused');
    }
    PipelineMetrics.recordTrackStart();
    return true;
  }

  async onNetworkPathChanged(): Promise<void> {
    void this.standby.cancel();
    if (this.active.streamResource?.isCurrent() && !this.active.canKeepStreamingOnNetworkChange()) {
      if (this.wantsPlay) {
        const positionMs: number = this.getResumePositionMs();
        this.beginRecovery(positionMs);
        await this.openActive(positionMs);
        PipelineMetrics.recordMigrate();
      } else if (this.held === null) {
        await this.pause(true);
      }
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
    if ((this.held === null || this.recovery.active) &&
      (phase === 'loading' || phase === 'buffering' || phase === 'playing' || phase === 'paused')) {
      await this.active.sink.setPlaying(true);
    } else {
      const positionMs: number = this.getResumePositionMs();
      this.allowLocal = phase === 'error' || this.allowLocal;
      this.beginRecovery(positionMs);
      await this.openActive(positionMs);
    }
  }

  pause(releaseSource: boolean = false): Promise<void> {
    this.wantsPlay = false;
    if (releaseSource || this.recovery.active || this.getPhase() === 'loading') {
      this.generation++;
      this.held = { positionMs: this.getResumePositionMs(), phase: 'paused' };
      const stopping: Promise<void> = this.active.suspendSource();
      this.endRecovery();
      this.callbacks?.onPhaseChanged('paused');
      return stopping;
    }
    return this.active.sink.setPlaying(false);
  }

  isPlaybackRequested(includeFailed: boolean = false): boolean {
    return this.wantsPlay && this.active.streamResource !== null &&
      (includeFailed || this.recovery.active || this.held?.phase !== 'error');
  }

  getPositionMs(): number {
    return this.recovery.active ? this.recovery.positionMs : this.held?.positionMs ?? this.active.sink.getPositionMs();
  }

  getResumePositionMs(): number {
    return this.recovery.active ? this.recovery.positionMs :
      this.held?.positionMs ?? this.active.sink.getResumePositionMs();
  }

  getDurationMs(): number {
    return this.active.getDurationMs();
  }

  getPhase(): PlaySinkPhase {
    return this.held !== null && !this.recovery.active ? this.held.phase : this.active.sink.getPhase();
  }

  isBuffering(): boolean {
    return this.recovery.active || this.getPhase() === 'buffering';
  }

  onPhaseChanged(phase: PlaySinkPhase): void {
    if (phase === 'error' || this.active.streamResource === null || (this.held !== null && !this.recovery.active)) {
      return;
    }
    if (this.recovery.active && (phase === 'playing' || phase === 'paused')) {
      this.held = null;
      this.endRecovery();
    }
    this.callbacks?.onPhaseChanged(phase);
  }

  onPositionChanged(positionMs: number): void {
    if (!this.recovery.active) {
      this.recovery.observeProgress(positionMs);
      this.callbacks?.onPositionChanged(positionMs);
    }
  }

  onSeekCompleted(positionMs: number): void {
    if (!this.recovery.active) {
      this.recovery.clear();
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
    if (this.active.localPath !== null && this.allowLocal && !resource.localOnly) {
      this.allowLocal = false;
      void this.fallbackFromLocal(error, generation);
      return;
    }
    if (this.active.isStreamingFrom('local')) {
      if (!EndpointRouter.handBackToRemote('stream_fallback', this.active.getOpenedServerUrl())) {
        void this.onNetworkPathChanged();
      }
      return;
    }
    const canRetry: boolean = this.wantsPlay && !resource.localOnly && isRetryablePlaybackError(error);
    if (canRetry && !this.recovery.active) {
      this.beginRecovery(this.getResumePositionMs(), true);
    }
    if (!canRetry || !this.recovery.schedule((): void => {
      if (generation === this.generation) {
        void this.openActive(this.recovery.positionMs);
      }
    })) {
      this.held = { positionMs: this.getResumePositionMs(), phase: 'error' };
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

  private async fallbackFromLocal(error: Error, generation: number): Promise<void> {
    const positionMs: number = this.getResumePositionMs();
    if (!this.recovery.active) {
      this.beginRecovery(positionMs);
    }
    await this.active.removeInvalidCache(error);
    if (generation === this.generation) {
      await this.openActive(positionMs);
    }
  }

  private beginRecovery(positionMs: number, keepAttempts: boolean = false): void {
    this.recovery.begin(positionMs, keepAttempts);
    this.callbacks?.onEnterBuffering(positionMs);
  }

  private endRecovery(): void {
    if (this.recovery.active) {
      this.recovery.finish();
      this.callbacks?.onExitBuffering();
    }
  }

  private invalidateActive(): void {
    this.generation++;
    this.recovery.clear();
    this.wantsPlay = false;
    this.held = null;
  }
}
