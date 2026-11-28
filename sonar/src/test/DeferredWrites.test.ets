import { describe, expect, it } from '@ohos/hypium';
import { DeferredWrites } from '../main/ets/sonar/common/DeferredWrites';

export default function deferredWritesTest(): void {
  describe('DeferredWrites', () => {
    it('flushes a newer revision when an older write fails', 0, async () => {
      let startFirst: () => void = (): void => {};
      let finishFirst: (written: boolean) => void = (): void => {};
      const firstStarted: Promise<void> = new Promise((resolve) => { startFirst = resolve; });
      const firstResult: Promise<boolean> = new Promise((resolve) => { finishFirst = resolve; });
      let attempts: number = 0;
      const writes: DeferredWrites = new DeferredWrites(async (): Promise<boolean> => {
        if (++attempts === 1) {
          startFirst();
          return await firstResult;
        }
        return true;
      }, 5000);

      writes.markDirty();
      const firstFlush: Promise<void> = writes.flush();
      await firstStarted;
      writes.markDirty();
      const nextFlush: Promise<void> = writes.flush();
      finishFirst(false);

      await firstFlush;
      await nextFlush;
      await writes.close(false);
      expect(attempts).assertEqual(2);
    });
  });
}
