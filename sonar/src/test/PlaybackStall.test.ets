import { describe, expect, it } from '@ohos/hypium';
import { isRetryablePlaybackError } from '../main/ets/sonar/playback/pipeline/PlaybackRecovery';
import { PlaybackStallWatchdog, StallTimer } from '../main/ets/sonar/playback/pipeline/PlaybackStallWatchdog';

class ManualStallTimer implements StallTimer {
  private callback: (() => void) | null = null;
  delayMs: number = 0;

  schedule(callback: () => void, delayMs: number): number {
    this.callback = callback;
    this.delayMs = delayMs;
    return 1;
  }

  cancel(_id: number): void {
    this.callback = null;
  }

  fire(): void {
    const callback: (() => void) | null = this.callback;
    this.callback = null;
    callback?.();
  }
}

class PlaybackFailure extends Error {
  readonly code: number;

  constructor(code: number) {
    super('AVPlayer failure');
    this.code = code;
  }
}

export default function playbackStallTest(): void {
  describe('PlaybackStall', () => {
    it('recovers network resource and TLS errors while leaving unsupported media terminal', 0, () => {
      expect(isRetryablePlaybackError(new PlaybackFailure(5411007) as Error)).assertTrue();
      expect(isRetryablePlaybackError(new PlaybackFailure(5411009) as Error)).assertTrue();
      expect(isRetryablePlaybackError(new PlaybackFailure(5400106) as Error)).assertFalse();
    });
    it('marks buffering before recovering a stream that stops advancing', 0, () => {
      const timer: ManualStallTimer = new ManualStallTimer();
      const events: string[] = [];
      const watchdog: PlaybackStallWatchdog = new PlaybackStallWatchdog(
        (stalled: boolean): void => { events.push(stalled ? 'buffering' : 'playing'); },
        (): void => { events.push('timeout'); }, timer);
      watchdog.start(false);
      expect(timer.delayMs).assertEqual(1500);
      timer.fire();
      expect(events.join(',')).assertEqual('buffering');
      expect(timer.delayMs).assertEqual(12000);
      timer.fire();
      expect(events.join(',')).assertEqual('buffering,timeout');
    });

    it('cancels recovery on progress or stop and times initially buffering sources', 0, () => {
      const timer: ManualStallTimer = new ManualStallTimer();
      let timeouts: number = 0;
      const watchdog: PlaybackStallWatchdog = new PlaybackStallWatchdog(
        (_stalled: boolean): void => {}, (): void => { timeouts++; }, timer);
      watchdog.start(true);
      expect(timer.delayMs).assertEqual(12000);
      watchdog.advance();
      expect(watchdog.isBuffering()).assertFalse();
      expect(timer.delayMs).assertEqual(1500);
      watchdog.stop();
      timer.fire();
      expect(timeouts).assertEqual(0);
      watchdog.start(true);
      timer.fire();
      expect(timeouts).assertEqual(1);
    });
  });
}
