import { media } from '@kit.MediaKit';
import { Logger } from '../../common/Logger';
import { PlaySinkPhase } from './PlaybackPipelineEvents';

const PROGRESS_STALL_MS: number = 1500;
const STREAM_BUFFER_CAPACITY_MB: number = 20;
const STREAM_START_BUFFER_SECONDS: number = 3;

/** The native player manages data read-ahead. This tracks whether audio is actually advancing. */
export class OnlineAudioBuffer {
  private readonly player: media.AVPlayer;
  private readonly onPhase: (phase: PlaySinkPhase) => void;
  private watching: boolean = false;
  private waitingForData: boolean = false;
  private stalled: boolean = false;
  private timer: number = -1;

  constructor(player: media.AVPlayer, onPhase: (phase: PlaySinkPhase) => void) {
    this.player = player;
    this.onPhase = onPhase;
    player.on('bufferingUpdate', (type: media.BufferingInfoType): void => {
      if (type === media.BufferingInfoType.BUFFERING_START) {
        this.waitingForData = true;
        if (this.watching) {
          this.setStalled(true);
        }
      } else if (type === media.BufferingInfoType.BUFFERING_END) {
        // Data being ready is not yet a frame being played.
        this.waitingForData = false;
      }
    });
  }

  async configure(): Promise<void> {
    try {
      await this.player.setPlaybackStrategy({
        preferredBufferDuration: STREAM_BUFFER_CAPACITY_MB,
        preferredBufferDurationForPlaying: STREAM_START_BUFFER_SECONDS
      });
    } catch (err) {
      Logger.warn('OnlineAudioBuffer', `using native streaming defaults: ${(err as Error).message}`);
    }
  }

  isWaitingForData(): boolean {
    return this.waitingForData;
  }

  isBuffering(): boolean {
    return this.stalled;
  }

  updatePhase(phase: PlaySinkPhase): PlaySinkPhase {
    if (phase !== 'playing') {
      this.stop();
      return phase;
    }
    if (!this.watching) {
      this.watching = true;
      this.stalled = this.waitingForData;
      if (!this.stalled) {
        this.armWatchdog();
      }
    }
    return this.stalled ? 'buffering' : 'playing';
  }

  observeProgress(advanced: boolean): void {
    if (advanced && this.watching && !this.waitingForData) {
      this.setStalled(false);
      this.armWatchdog();
    }
  }

  stop(): void {
    this.watching = false;
    this.stalled = false;
    this.clearWatchdog();
  }

  private setStalled(stalled: boolean): void {
    if (this.stalled !== stalled) {
      this.stalled = stalled;
      this.clearWatchdog();
      this.onPhase(stalled ? 'buffering' : 'playing');
    }
  }

  private armWatchdog(): void {
    this.clearWatchdog();
    this.timer = setTimeout((): void => {
      this.timer = -1;
      if (this.watching) {
        this.setStalled(true);
      }
    }, PROGRESS_STALL_MS);
  }

  private clearWatchdog(): void {
    if (this.timer >= 0) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }
}
