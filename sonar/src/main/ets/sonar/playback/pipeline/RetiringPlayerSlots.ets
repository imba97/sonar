import { Logger } from '../../common/Logger';
import { CancelToken } from '../../network/transport/CancelToken';
import { AudioRenderSinkListener } from './PlaybackPipelineEvents';
import { PlayerSlot } from './PlayerSlot';

const MAX_RETIRING_SLOTS: number = 2;

/** Release old native players without blocking the next track. Bound overlap during rapid switching. */
export class RetiringPlayerSlots {
  private readonly pending: Set<Promise<void>> = new Set();
  private readonly releaseListeners: Set<() => void> = new Set();

  handoff(previous: PlayerSlot, next: PlayerSlot, listener: AudioRenderSinkListener): PlayerSlot {
    const released: Promise<void> = previous.release().catch((err: Error): void => {
      Logger.warn('RetiringPlayerSlots', `release failed: ${err.message}`);
    }).finally((): void => {
      this.pending.delete(released);
      this.releaseListeners.forEach((notify: () => void): void => notify());
    });
    this.pending.add(released);
    next.sink.setListener(listener);
    return next;
  }

  async waitForCapacity(selection?: CancelToken): Promise<void> {
    while (this.pending.size >= MAX_RETIRING_SLOTS && !selection?.isCancelled) {
      await new Promise<void>((resolve) => {
        const ready = (): void => {
          this.releaseListeners.delete(ready);
          selection?.offCancel(ready);
          resolve();
        };
        this.releaseListeners.add(ready);
        selection?.onCancel(ready);
      });
    }
  }

  async drain(): Promise<void> {
    await Promise.all(Array.from(this.pending));
  }
}
