import { media } from '@kit.MediaKit';
import { Logger } from '../../common/Logger';
import { PlaySinkPhase } from './PlaybackPipelineEvents';
import { PlaybackStallWatchdog } from './PlaybackStallWatchdog';

const STREAM_BUFFER_CAPACITY_MB: number = 20;
const STREAM_START_BUFFER_SECONDS: number = 3;

/** The native player manages data read-ahead. This tracks whether audio is actually advancing. */
export class OnlineAudioBuffer {
  private readonly player: media.AVPlayer;
  private readonly watchdog: PlaybackStallWatchdog;
  private waitingForData: boolean = false;

  constructor(player: media.AVPlayer, onPhase: (phase: PlaySinkPhase) => void, onTimeout: () => void) {
    this.player = player;
    this.watchdog = new PlaybackStallWatchdog((stalled: boolean): void =>
      onPhase(stalled ? 'buffering' : 'playing'), onTimeout);
    player.on('bufferingUpdate', (type: media.BufferingInfoType): void => {
      if (type === media.BufferingInfoType.BUFFERING_START) {
        this.waitingForData = true;
        this.watchdog.waitForData();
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
    return this.watchdog.isBuffering();
  }

  updatePhase(phase: PlaySinkPhase): PlaySinkPhase {
    if (phase !== 'playing') {
      this.stop();
      return phase;
    }
    this.watchdog.start(this.waitingForData);
    return this.isBuffering() ? 'buffering' : 'playing';
  }

  observeProgress(advanced: boolean): void {
    if (advanced && !this.waitingForData) {
      this.watchdog.advance();
    }
  }

  stop(): void {
    this.watchdog.stop();
  }
}
