import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { Song } from '../api/SubsonicTypes';
import { AuthStore, SavedAuth } from '../auth/AuthStore';
import { Logger } from '../common/Logger';
import { SubsonicUrlUtil } from '../network/api/SubsonicUrlUtil';

const STORE_NAME: string = 'sonar_recent_play';
const KEY_PREFIX: string = 'recent_play_';
const MAX_ENTRIES: number = 300;
const PERSIST_DEBOUNCE_MS: number = 400;
const RETENTION_MS: number = 30 * 24 * 60 * 60 * 1000;

export interface RecentPlayEntry {
  readonly songId: string;
  readonly playedAt: number;
  readonly song?: Song;
}

export type RecentPlayRemovalResult = 'removed' | 'failed' | 'skipped';
type RecentPlayListener = (entries: readonly RecentPlayEntry[], removedSongId: string | null) => void;

/** 按账号保存最近播放及已知的歌曲信息。 */
export class RecentPlayHistoryStore {
  private static instance: RecentPlayHistoryStore | null = null;
  private store: preferences.Preferences | null = null;
  private context: common.UIAbilityContext | null = null;
  private entries: RecentPlayEntry[] = [];
  private loadedAccountKey: string = '';
  private accountLoad: Promise<void> | null = null;
  private accountGeneration: number = 0;
  private persistTimerId: number = -1;
  private pendingWrites: Promise<void> = Promise.resolve();
  private pendingRemoval: Promise<RecentPlayRemovalResult> | null = null;
  private readonly listeners: Set<RecentPlayListener> = new Set<RecentPlayListener>();

  private constructor() {
  }

  static getInstance(): RecentPlayHistoryStore {
    if (RecentPlayHistoryStore.instance === null) {
      RecentPlayHistoryStore.instance = new RecentPlayHistoryStore();
    }
    return RecentPlayHistoryStore.instance;
  }

  subscribe(listener: RecentPlayListener): () => void {
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  private publishChanges(removedSongId: string | null = null): void {
    for (const listener of this.listeners) {
      listener(this.entries, removedSongId);
    }
  }

  async init(context: common.UIAbilityContext): Promise<void> {
    this.context = context;
    if (this.store !== null) {
      await this.ensureAccountLoaded();
      return;
    }
    try {
      this.store = await preferences.getPreferences(context, { name: STORE_NAME });
      await this.ensureAccountLoaded();
    } catch (err) {
      Logger.error('RecentPlayHistoryStore', `init failed: ${(err as Error).message}`);
    }
  }

  async ensureReady(): Promise<void> {
    if (this.store !== null) {
      await this.ensureAccountLoaded();
      return;
    }
    if (this.context === null) {
      return;
    }
    await this.init(this.context);
  }

  async recordPlay(song: Song, playedAtMs: number): Promise<void> {
    const auth: SavedAuth | null = AuthStore.getInstance().getCredentials();
    await this.ensureReady();
    const generation: number = this.accountGeneration;
    while (this.pendingRemoval !== null && this.isCurrentAccount(auth, generation)) {
      await this.pendingRemoval;
    }
    if (song.id.length === 0 || this.loadedAccountKey.length === 0 ||
      !this.isCurrentAccount(auth, generation)) {
      return;
    }
    const rest: RecentPlayEntry[] = this.entries.filter((entry: RecentPlayEntry) => entry.songId !== song.id);
    const next: RecentPlayEntry[] = [{ songId: song.id, playedAt: playedAtMs, song: song }, ...rest];
    this.entries = RecentPlayHistoryStore.trimEntries(next, playedAtMs);
    this.schedulePersist();
    this.publishChanges();
  }

  async removeSong(songId: string): Promise<RecentPlayRemovalResult> {
    const auth: SavedAuth | null = AuthStore.getInstance().getCredentials();
    await this.ensureReady();
    const generation: number = this.accountGeneration;
    if (songId.length === 0 || !this.isCurrentAccount(auth, generation)) {
      return 'skipped';
    }
    const store: preferences.Preferences | null = this.store;
    const accountKey: string = this.loadedAccountKey;
    if (store === null || accountKey.length === 0) {
      return 'failed';
    }
    // 先写入已排队的播放记录，再按顺序处理移除。
    const removal: Promise<RecentPlayRemovalResult> = this.flushPending().then((): Promise<RecentPlayRemovalResult> =>
      this.persistRemoval(store, accountKey, auth, generation, songId));
    this.pendingRemoval = removal;
    this.pendingWrites = removal.then((): void => {});
    try {
      return await removal;
    } finally {
      if (this.pendingRemoval === removal) {
        this.pendingRemoval = null;
      }
    }
  }

  async snapshot(): Promise<RecentPlayEntry[]> {
    const auth: SavedAuth | null = AuthStore.getInstance().getCredentials();
    await this.ensureReady();
    if (auth === null || auth !== AuthStore.getInstance().getCredentials()) {
      return [];
    }
    const retained: RecentPlayEntry[] = RecentPlayHistoryStore.trimEntries(this.entries, Date.now());
    if (this.pendingRemoval === null && retained.length !== this.entries.length) {
      this.entries = retained;
      this.schedulePersist();
      return retained.slice();
    }
    return retained;
  }

  clearMemory(): void {
    void this.flushPending();
    this.entries = [];
    this.loadedAccountKey = '';
    this.accountGeneration++;
    this.accountLoad = null;
  }

  flushPending(): Promise<void> {
    if (this.persistTimerId < 0) {
      return this.pendingWrites;
    }
    clearTimeout(this.persistTimerId);
    this.persistTimerId = -1;
    const store: preferences.Preferences | null = this.store;
    const accountKey: string = this.loadedAccountKey;
    const entries: RecentPlayEntry[] = this.entries;
    if (store !== null && accountKey.length > 0) {
      this.pendingWrites = this.pendingWrites.then(async (): Promise<void> => {
        await this.persist(store, accountKey, entries);
      });
    }
    return this.pendingWrites;
  }

  private schedulePersist(): void {
    if (this.persistTimerId >= 0) {
      clearTimeout(this.persistTimerId);
    }
    this.persistTimerId = setTimeout((): void => { void this.flushPending(); }, PERSIST_DEBOUNCE_MS);
  }

  private async ensureAccountLoaded(): Promise<void> {
    const accountKey: string = RecentPlayHistoryStore.computeAccountKey();
    if (accountKey === this.loadedAccountKey) {
      await this.accountLoad;
      return;
    }
    this.clearMemory();
    if (this.store === null || accountKey.length === 0) {
      return;
    }
    this.loadedAccountKey = accountKey;
    const generation: number = this.accountGeneration;
    const task: Promise<void> = this.loadAccountEntries(this.store, accountKey, generation);
    this.accountLoad = task;
    try {
      await task;
    } finally {
      if (this.accountLoad === task) {
        this.accountLoad = null;
      }
    }
  }

  private async loadAccountEntries(store: preferences.Preferences, accountKey: string,
    generation: number): Promise<void> {
    try {
      await this.pendingWrites;
      const raw: string = (await store.get(`${KEY_PREFIX}${accountKey}`, '[]')) as string;
      if (generation !== this.accountGeneration || accountKey !== RecentPlayHistoryStore.computeAccountKey()) {
        return;
      }
      const parsed: RecentPlayEntry[] = JSON.parse(raw) as RecentPlayEntry[];
      if (!Array.isArray(parsed)) {
        this.entries = [];
        return;
      }
      const normalized: RecentPlayEntry[] = [];
      for (let i: number = 0; i < parsed.length; i++) {
        const item: RecentPlayEntry = parsed[i];
        if (item !== null && typeof item.songId === 'string' && item.songId.length > 0 && item.playedAt > 0) {
          const song: Song | undefined = item.song?.id === item.songId && typeof item.song.title === 'string' ?
            item.song : undefined;
          normalized.push({ songId: item.songId, playedAt: item.playedAt, song: song });
        }
      }
      this.entries = RecentPlayHistoryStore.trimEntries(normalized, Date.now());
    } catch (err) {
      Logger.warn('RecentPlayHistoryStore', `load failed: ${(err as Error).message}`);
    }
  }

  private isCurrentAccount(auth: SavedAuth | null, generation: number): boolean {
    return auth !== null && auth === AuthStore.getInstance().getCredentials() && generation === this.accountGeneration;
  }

  private async persistRemoval(store: preferences.Preferences, accountKey: string, auth: SavedAuth | null,
    generation: number, songId: string): Promise<RecentPlayRemovalResult> {
    if (!this.isCurrentAccount(auth, generation)) {
      return 'skipped';
    }
    const previous: RecentPlayEntry[] = this.entries;
    const next: RecentPlayEntry[] = previous.filter((entry: RecentPlayEntry) => entry.songId !== songId);
    if (next.length === previous.length) {
      return 'skipped';
    }
    if (!(await this.persist(store, accountKey, next))) {
      // flush 失败时，put 的值可能仍留在 Preferences 的内存中。
      await this.persist(store, accountKey, previous);
      return this.isCurrentAccount(auth, generation) ? 'failed' : 'skipped';
    }
    if (!this.isCurrentAccount(auth, generation)) {
      return 'skipped';
    }
    this.entries = next;
    this.publishChanges(songId);
    return 'removed';
  }

  private async persist(store: preferences.Preferences, accountKey: string,
    entries: RecentPlayEntry[]): Promise<boolean> {
    try {
      await store.put(`${KEY_PREFIX}${accountKey}`, JSON.stringify(entries));
      await store.flush();
      return true;
    } catch (err) {
      Logger.warn('RecentPlayHistoryStore', `persist failed: ${(err as Error).message}`);
      return false;
    }
  }

  private static computeAccountKey(): string {
    const auth = AuthStore.getInstance().getCredentials();
    if (auth === null) {
      return '';
    }
    let server: string = auth.remoteServerUrl;
    try {
      server = SubsonicUrlUtil.normalizeServerUrl(auth.remoteServerUrl);
    } catch (_err) {
      server = auth.remoteServerUrl.trim();
    }
    return `${server}::${auth.username}`;
  }

  private static trimEntries(entries: RecentPlayEntry[], nowMs: number): RecentPlayEntry[] {
    const cutoff: number = nowMs - RETENTION_MS;
    const retained: RecentPlayEntry[] = [];
    for (let i: number = 0; i < entries.length; i++) {
      const entry: RecentPlayEntry = entries[i];
      if (entry.playedAt >= cutoff) {
        retained.push(entry);
      }
    }
    return retained.length > MAX_ENTRIES ? retained.slice(0, MAX_ENTRIES) : retained;
  }
}
