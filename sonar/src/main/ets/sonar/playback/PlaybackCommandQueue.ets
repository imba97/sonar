export class PlaybackCommandQueue {
  private pending: Promise<void> = Promise.resolve();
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

  runWithFallback<T>(work: () => Promise<T>, fallback: T): Promise<T> {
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
