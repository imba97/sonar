import { SavedAuth } from '../../auth/AuthStore';

/** Requests keep the map they entered, even when the account changes before completion. */
export class ScrobbleRequests {
  private owner: SavedAuth | null = null;
  private pending: Map<string, Promise<void>> = new Map();

  clear(): void {
    this.owner = null;
    this.pending = new Map();
  }

  share(owner: SavedAuth, key: string, send: () => Promise<void>): Promise<void> {
    if (owner !== this.owner) {
      this.clear();
      this.owner = owner;
    }
    const pending: Map<string, Promise<void>> = this.pending;
    const existing: Promise<void> | undefined = pending.get(key);
    if (existing !== undefined) {
      return existing;
    }
    const task: Promise<void> = send().finally((): void => { pending.delete(key); });
    pending.set(key, task);
    return task;
  }
}
