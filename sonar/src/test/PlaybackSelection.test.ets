import { describe, expect, it } from '@ohos/hypium';
import { CancelToken } from '../main/ets/sonar/network/transport/CancelToken';
import { PlaybackCommandQueue } from '../main/ets/sonar/playback/PlaybackCommandQueue';
import { AudioRenderSinkListener } from '../main/ets/sonar/playback/pipeline/PlaybackPipelineEvents';
import { PlayerSlot } from '../main/ets/sonar/playback/pipeline/PlayerSlot';
import { RetiringPlayerSlots } from '../main/ets/sonar/playback/pipeline/RetiringPlayerSlots';

class HeldReleaseSlot extends PlayerSlot {
  private finishRelease: () => void = (): void => {};
  private readonly released: Promise<void> = new Promise((resolve) => { this.finishRelease = resolve; });

  release(): Promise<void> { return this.released; }
  finish(): void { this.finishRelease(); }
}

export default function playbackSelectionTest(): void {
  describe('PlaybackSelection', () => {
    it('lets the latest request reach capacity before an old release finishes', 0, async () => {
      const listener: AudioRenderSinkListener = {
        onPhaseChanged: (): void => {},
        onPositionChanged: (): void => {},
        onSeekCompleted: (): void => {},
        onDurationChanged: (): void => {},
        onCompleted: (): void => {},
        onError: (): void => {}
      };
      const first: HeldReleaseSlot = new HeldReleaseSlot();
      const second: HeldReleaseSlot = new HeldReleaseSlot();
      const slots: RetiringPlayerSlots = new RetiringPlayerSlots();
      slots.handoff(first, second, listener);
      slots.handoff(second, new PlayerSlot(), listener);

      const commands: PlaybackCommandQueue = new PlaybackCommandQueue((): boolean => true);
      let entered: () => void = (): void => {};
      const running: Promise<void> = new Promise((resolve) => { entered = resolve; });
      let latestEntered: () => void = (): void => {};
      const latestRunning: Promise<void> = new Promise((resolve) => { latestEntered = resolve; });
      const played: string[] = [];
      const previous: Promise<void> = commands.runLatestSelection(async (selection: CancelToken): Promise<void> => {
        entered();
        await slots.waitForCapacity(selection);
        if (!selection.isCancelled) {
          played.push('previous');
        }
      });
      await running;
      const latest: Promise<void> = commands.runLatestSelection(async (selection: CancelToken): Promise<void> => {
        latestEntered();
        await slots.waitForCapacity(selection);
        played.push('latest');
      });
      await latestRunning;
      expect(played.length).assertEqual(0);
      first.finish();
      await Promise.all([previous, latest]);
      second.finish();
      await slots.drain();
      expect(played.join(',')).assertEqual('latest');
    });
  });
}
