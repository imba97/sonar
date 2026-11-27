import { Logger } from '../../common/Logger';
import { StreamResource } from '../../network/media/StreamResource';
import { AudioRenderSinkListener } from './AudioRenderSink';
import { PlayerSlot } from './PlayerSlot';

/** An unprepared slot is cancellable as soon as it owns a stream. */
export class StandbyPlayer {
  private slot: PlayerSlot | null = null;
  private retiring: Promise<void> = Promise.resolve();
  private onFailed: ((resource: StreamResource) => void) | null = null;

  setFailureCallback(callback: ((resource: StreamResource) => void) | null): void {
    this.onFailed = callback;
  }

  async prepare(resource: StreamResource, durationMs: number): Promise<void> {
    const previous: PlayerSlot | null = this.slot;
    const slot: PlayerSlot = new PlayerSlot();
    slot.streamResource = resource;
    slot.durationHint = durationMs;
    this.slot = slot;
    const listener: AudioRenderSinkListener = {
      onPhaseChanged: (): void => {},
      onPositionChanged: (): void => {},
      onSeekCompleted: (): void => {},
      onDurationChanged: (): void => {},
      onCompleted: (): void => {},
      onError: (error: Error): void => this.fail(slot, resource, error)
    };
    slot.sink.setListener(listener);
    if (previous !== null) {
      this.retire(previous);
    }
    try {
      await this.retiring;
      if (this.slot === slot) {
        await slot.open(0, false);
      }
    } catch (err) {
      this.fail(slot, resource, err as Error);
    }
  }

  takeForPlayback(songId: string): PlayerSlot | null {
    const slot: PlayerSlot | null = this.slot;
    if (slot === null || slot.streamResource?.songId !== songId || !slot.streamResource.isCurrent() ||
      !slot.isOnCurrentEndpoint() || !slot.sink.hasSource()) {
      return null;
    }
    const phase = slot.sink.getPhase();
    if (phase !== 'loading' && phase !== 'paused') {
      return null;
    }
    this.slot = null;
    slot.sink.setListener(null);
    return slot;
  }

  cancel(resource?: StreamResource): Promise<void> {
    const slot: PlayerSlot | null = this.slot;
    if (slot !== null && (resource === undefined || slot.streamResource === resource)) {
      this.slot = null;
      this.retire(slot);
    }
    return this.retiring;
  }

  private fail(slot: PlayerSlot, resource: StreamResource, error: Error): void {
    if (this.slot === slot) {
      Logger.warn('StandbyPlayer', `prepare failed: ${error.message}`);
      void this.cancel(resource);
      this.onFailed?.(resource);
    }
  }

  private retire(slot: PlayerSlot): void {
    this.retiring = Promise.all([this.retiring, slot.release()]).then((): void => {});
  }
}
