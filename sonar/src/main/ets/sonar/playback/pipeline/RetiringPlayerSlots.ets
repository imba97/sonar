import { Logger } from '../../common/Logger';
import { AudioRenderSinkListener } from './PlaybackPipelineEvents';
import { PlayerSlot } from './PlayerSlot';

const MAX_RETIRING_SLOTS: number = 2;

/** Release old native players without blocking the next track. Bound overlap during rapid switching. */
export class RetiringPlayerSlots {
  private readonly pending: Set<Promise<void>> = new Set();

  handoff(previous: PlayerSlot, next: PlayerSlot, listener: AudioRenderSinkListener): PlayerSlot {
    const released: Promise<void> = previous.release().catch((err: Error): void => {
      Logger.warn('RetiringPlayerSlots', `release failed: ${err.message}`);
    }).finally((): void => {
      this.pending.delete(released);
    });
    this.pending.add(released);
    next.sink.setListener(listener);
    return next;
  }

  async waitForCapacity(): Promise<void> {
    while (this.pending.size >= MAX_RETIRING_SLOTS) {
      await Promise.race(Array.from(this.pending));
    }
  }

  async drain(): Promise<void> {
    await Promise.all(Array.from(this.pending));
  }
}
