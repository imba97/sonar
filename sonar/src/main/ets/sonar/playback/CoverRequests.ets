import { CancelToken } from '../network/transport/CancelToken';

interface CoverRequest<T> {
  token: CancelToken;
  completion: Promise<T | null>;
}

export class CoverRequests<T> {
  private readonly requests: Map<string, CoverRequest<T>> = new Map();

  hasActive(id: string): boolean {
    return this.requests.get(id)?.token.isCancelled === false;
  }

  cancel(id: string): void {
    this.requests.get(id)?.token.cancel();
  }

  async clear(): Promise<void> {
    const tasks: CoverRequest<T>[] = Array.from(this.requests.values());
    for (const task of tasks) {
      task.token.cancel();
    }
    await Promise.allSettled(tasks.map((task: CoverRequest<T>): Promise<T | null> => task.completion));
  }

  async run(id: string, canRun: () => boolean, work: (token: CancelToken) => Promise<T | null>): Promise<T | null> {
    let request: CoverRequest<T> | undefined = this.requests.get(id);
    while (request?.token.isCancelled) {
      await request.completion.catch((): null => null);
      request = this.requests.get(id);
    }
    if (!canRun()) {
      return null;
    }
    if (request !== undefined) {
      return await request.completion;
    }
    const token: CancelToken = new CancelToken();
    const completion: Promise<T | null> = Promise.resolve().then(() => token.isCancelled ? null : work(token))
      .finally((): void => { this.requests.delete(id); });
    this.requests.set(id, { token, completion });
    return await completion;
  }
}
