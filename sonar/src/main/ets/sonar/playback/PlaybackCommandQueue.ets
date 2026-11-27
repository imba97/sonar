import { CancelToken } from '../network/transport/CancelToken';

export class PlaybackCommandQueue {
  private pending: Promise<void> = Promise.resolve();
  private latestSelection: CancelToken | null = null;
  private readonly isUsable: () => boolean;

  constructor(isUsable: () => boolean) {
    this.isUsable = isUsable;
  }

  drain(): Promise<void> {
    return this.pending;
  }

  run(work: () => Promise<void>): Promise<void> {
    return this.runWithFallback(work, undefined);
  }

  runLatestSelection(work: (selection: CancelToken) => Promise<void>): Promise<void> {
    this.latestSelection?.cancel();
    const selection: CancelToken = new CancelToken();
    this.latestSelection = selection;
    return this.enqueue(async (): Promise<void> => {
      if (!selection.isCancelled) {
        await work(selection);
      }
    }, undefined).catch((err: Error): void => {
      if (!selection.isCancelled) {
        throw err;
      }
    }).finally((): void => {
      if (this.latestSelection === selection) {
        this.latestSelection = null;
      }
    });
  }

  runWithFallback<T>(work: () => Promise<T>, fallback: T): Promise<T> {
    // Relative playback and queue edits keep their order between explicit selections.
    this.latestSelection = null;
    return this.enqueue(work, fallback);
  }

  private enqueue<T>(work: () => Promise<T>, fallback: T): Promise<T> {
    const task: Promise<T> = this.pending.then(async (): Promise<T> => {
      if (!this.isUsable()) {
        return fallback;
      }
      try {
        return await work();
      } catch (err) {
        if (!this.isUsable()) {
          return fallback;
        }
        throw err as Error;
      }
    });
    this.pending = task.then((): void => {}, (): void => {});
    return task;
  }
}
