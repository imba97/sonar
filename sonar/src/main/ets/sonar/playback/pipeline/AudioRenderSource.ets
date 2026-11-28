import { fileIo } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import {
  attachLocalAudioSource, closeLocalAudioSource, muteRetiringAudioPlayer, releaseAudioPlayer
} from './AudioPlayerLifecycle';
import { OnlineAudioBuffer } from './OnlineAudioBuffer';
import { AudioRenderSinkListener, PlaySinkPhase } from './PlaybackPipelineEvents';
import { createPlaybackTimeoutError } from './PlaybackRecovery';

const READY_TIMEOUT_MS: number = 20_000;

/** Native callbacks and the local fd belong to a single source. */
export class AudioRenderSource {
  private readonly player: media.AVPlayer;
  private readonly listener: AudioRenderSinkListener;
  private readonly isCurrent: () => boolean;
  private localFile: fileIo.File | null = null;
  private buffer: OnlineAudioBuffer | null = null;
  private active: boolean = true;
  private wantsPlay: boolean;
  private intent: number = 0;
  private opening: boolean = true;
  private mutedForOpening: boolean = false;
  private initialSeek: number;
  private seekTarget: number | null = null;
  private queuedSeek: number | null = null;
  private position: number = 0;
  private duration: number = 0;
  private timeout: number = -1;
  private readyTask: Promise<void> | null = null;
  private intentOperations: Promise<void> = Promise.resolve();

  constructor(player: media.AVPlayer, positionMs: number, autoPlay: boolean, isCurrent: () => boolean,
    listener: AudioRenderSinkListener) {
    this.player = player;
    this.initialSeek = positionMs;
    this.wantsPlay = autoPlay;
    this.isCurrent = isCurrent;
    this.listener = listener;
  }

  open(input: string, local: boolean): void {
    this.listen();
    this.armTimeout('source did not become ready');
    if (local) {
      this.localFile = attachLocalAudioSource(this.player, input);
    } else {
      this.buffer = new OnlineAudioBuffer(this.player, this.listener.onPhaseChanged,
        (): void => this.fail(createPlaybackTimeoutError('stream stopped advancing while buffering')));
      this.player.url = input;
    }
  }

  async release(): Promise<void> {
    this.active = false;
    this.buffer?.stop();
    this.clearTimeout();
    await releaseAudioPlayer(this.player);
    if (this.localFile !== null) {
      closeLocalAudioSource(this.localFile);
      this.localFile = null;
    }
  }

  getPositionMs(): number { return this.position; }
  getDurationMs(): number { return this.duration; }
  muteForRelease(): void { muteRetiringAudioPlayer(this.player); }

  getResumePositionMs(): number {
    return this.queuedSeek ?? this.seekTarget ?? (this.initialSeek > 0 ? this.initialSeek : this.position);
  }

  async setPlaying(playing: boolean): Promise<void> {
    this.wantsPlay = playing;
    if (!playing) {
      this.buffer?.stop();
    }
    this.intent++;
    if (this.isActive() && !this.opening) {
      try {
        await this.applyPlaybackIntent();
        if (!this.wantsPlay && this.isActive() && this.player.state === 'paused') {
          this.reportPhase('paused');
        }
      } catch (err) {
        this.fail(err as Error);
      }
    }
  }

  seek(position: number): boolean {
    const state: media.AVPlayerState = this.player.state;
    if (!this.isActive() || this.opening ||
      (state !== 'prepared' && state !== 'playing' && state !== 'paused' && state !== 'completed')) {
      return false;
    }
    if (this.seekTarget !== null) {
      this.queuedSeek = position;
    } else {
      this.issueSeek(position);
    }
    return true;
  }

  private listen(): void {
    this.player.on('stateChange', (state: string): void => {
      if (this.isActive()) {
        void this.onStateChange(state).catch((err: Error): void => this.fail(err));
      }
    });
    this.player.on('timeUpdate', (position: number): void => {
      if (this.isActive() && !this.opening && this.seekTarget === null && this.player.state !== 'completed' &&
        !this.buffer?.isWaitingForData()) {
        const advanced: boolean = position > this.position;
        this.position = position;
        this.buffer?.observeProgress(advanced);
        this.listener.onPositionChanged(position);
      }
    });
    this.player.on('durationUpdate', (duration: number): void => {
      this.updateDuration(duration);
    });
    this.player.on('seekDone', (position: number): void => {
      if (this.isActive() && this.seekTarget !== null) {
        void this.onSeekDone(position).catch((err: Error): void => this.fail(err));
      }
    });
    this.player.on('error', (err: Error): void => this.fail(err));
  }

  private async onStateChange(state: string): Promise<void> {
    switch (state) {
      case 'initialized':
        await this.buffer?.configure();
        if (this.isActive()) {
          await this.player.prepare();
        }
        return;
      case 'prepared':
        this.updateDuration(this.player.duration);
        if (this.duration > 0 && this.initialSeek >= this.duration) {
          this.initialSeek = 0;
        }
        if (this.initialSeek > 0) {
          this.player.setVolume(0);
          this.mutedForOpening = true;
        }
        if (this.initialSeek > 0 || this.wantsPlay) {
          // Start decoding before seeking, with audio muted until the seek completes.
          await this.player.play();
        } else {
          this.finishOpening('paused');
        }
        return;
      case 'playing':
        if (this.initialSeek > 0) {
          const target: number = this.initialSeek;
          this.initialSeek = 0;
          this.issueSeek(target);
        } else if (this.seekTarget === null && this.opening) {
          await this.settleOpening();
        } else if (!this.opening && this.seekTarget === null) {
          this.reportPhase('playing');
        }
        return;
      case 'paused':
        if (!this.opening && !(this.wantsPlay && this.buffer?.isBuffering())) {
          this.reportPhase('paused');
        }
        return;
      case 'stopped':
        if (!this.opening) {
          this.reportPhase('stopped');
        }
        return;
      case 'completed':
        if (!this.opening && this.seekTarget === null) {
          this.position = 0;
          this.reportPhase('completed');
          this.listener.onCompleted();
        }
        return;
    }
  }

  private issueSeek(position: number): void {
    this.buffer?.stop();
    this.seekTarget = position;
    this.armTimeout('seek did not finish');
    try {
      this.player.seek(position, media.SeekMode.SEEK_CLOSEST);
    } catch (err) {
      this.fail(err as Error);
    }
  }

  private async onSeekDone(position: number): Promise<void> {
    this.clearTimeout();
    this.seekTarget = null;
    this.position = position;
    if (this.opening) {
      await this.settleOpening();
      return;
    }
    const next: number | null = this.queuedSeek;
    this.queuedSeek = null;
    if (next !== null && next !== position) {
      this.issueSeek(next);
    } else {
      this.listener.onSeekCompleted(position);
      if (this.wantsPlay && this.player.state === 'playing') {
        this.reportPhase('playing');
      }
    }
  }

  private settleOpening(): Promise<void> {
    if (this.readyTask === null) {
      this.readyTask = this.applyPlaybackIntent().then((): void => {
        if (this.isActive()) {
          if (this.mutedForOpening) {
            this.player.setVolume(1);
            this.mutedForOpening = false;
          }
          this.finishOpening(this.player.state === 'playing' ? 'playing' : 'paused');
        }
      });
    }
    return this.readyTask;
  }

  private applyPlaybackIntent(): Promise<void> {
    const task: Promise<void> = this.intentOperations.then((): Promise<void> => this.reconcilePlaybackIntent());
    this.intentOperations = task.catch((): void => {});
    return task;
  }

  private async reconcilePlaybackIntent(): Promise<void> {
    let applied: number;
    do {
      if (!this.isActive()) {
        return;
      }
      applied = this.intent;
      const state: media.AVPlayerState = this.player.state;
      if (!this.wantsPlay && state === 'playing') {
        await this.player.pause();
      } else if (this.wantsPlay && (state === 'paused' || state === 'prepared' || state === 'completed')) {
        await this.player.play();
      }
    } while (applied !== this.intent);
  }

  private updateDuration(duration: number): void {
    if (this.isActive() && duration > 0 && duration !== this.duration) {
      this.duration = duration;
      this.listener.onDurationChanged(duration);
    }
  }

  private finishOpening(phase: PlaySinkPhase): void {
    this.opening = false;
    this.clearTimeout();
    this.reportPhase(phase);
    this.listener.onPositionChanged(this.position);
  }

  private reportPhase(phase: PlaySinkPhase): void {
    this.listener.onPhaseChanged(this.buffer?.updatePhase(phase) ?? phase);
  }

  private fail(error: Error): void {
    if (!this.isActive()) {
      return;
    }
    this.active = false;
    this.clearTimeout();
    if (this.player.state === 'playing') {
      void this.player.pause().catch((): void => {});
    }
    this.reportPhase('error');
    this.listener.onError(error);
  }

  private isActive(): boolean {
    return this.active && this.isCurrent();
  }

  private armTimeout(message: string): void {
    this.clearTimeout();
    this.timeout = setTimeout((): void => this.fail(createPlaybackTimeoutError(message)), READY_TIMEOUT_MS);
  }

  private clearTimeout(): void {
    if (this.timeout >= 0) {
      clearTimeout(this.timeout);
      this.timeout = -1;
    }
  }
}
