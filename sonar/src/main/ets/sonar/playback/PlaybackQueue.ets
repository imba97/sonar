import { Song } from '../api/SubsonicTypes';
import { resolveNextPlayback, resolvePreviousPlayback, resolveQueuedPlayback, PlaybackNavResult }
  from './PlaybackModeResolver';
import { PlaybackMode } from './PlaybackSnapshot';
import { PlaylistPersistence } from './PlaylistPersistence';
import { PlaylistEntry, PlaylistSnapshot } from './PlaylistSnapshot';
import { PlaylistStore } from './PlaylistStore';
import { ShuffleController } from './ShuffleController';

const POSITION_CHECKPOINT_MS: number = 15_000;

export class PlaybackQueue {
  private static nextEntryId: number = 0;
  private entries: PlaylistEntry[] = [];
  private playNextIds: number[] = [];
  private index: number = -1;
  private positionMs: number = 0;
  private lastCheckpointMs: number = 0;
  private mode: PlaybackMode = 'listLoop';
  private order: number[] = [];
  private cursor: number = 0;
  private previousRound: number[] | null = null;
  private nextRound: number[] | null = null;
  private nextPlan: PlaybackNavResult | null = null;
  private readonly persistence: PlaylistPersistence;
  private readonly onChanged?: () => void;

  constructor(persistence: PlaylistPersistence, onChanged?: () => void) {
    this.persistence = persistence;
    this.onChanged = onChanged;
  }

  get length(): number { return this.entries.length; }
  get currentIndex(): number { return this.index; }
  get resumePositionMs(): number { return this.positionMs; }
  get playbackMode(): PlaybackMode { return this.mode; }
  isLocalOnlyAt(index: number): boolean { return this.entries[index]?.localOnly === true; }

  current(): Song | null {
    return this.at(this.index);
  }

  at(index: number): Song | null {
    return this.entries[index]?.song ?? null;
  }

  fallbackCoverArtAt(index: number): string {
    return this.entries[index]?.fallbackCoverArtId ?? '';
  }

  indexOfEntry(entryId: number): number {
    return this.entries.findIndex((entry: PlaylistEntry): boolean => entry.id === entryId);
  }

  async restore(): Promise<void> {
    const saved = await this.persistence.load();
    if (saved !== null) {
      const localOnly: Set<number> = new Set<number>(saved.localOnlyIndices);
      this.entries = saved.songs.map((song: Song, index: number): PlaylistEntry =>
        PlaybackQueue.createEntry(song, saved.fallbackCoverArtIds[index], localOnly.has(index)));
      this.index = saved.currentIndex;
      this.positionMs = saved.positionMs;
      this.lastCheckpointMs = saved.positionMs;
      this.mode = saved.mode;
      this.playNextIds = saved.playNextIndices.map((index: number): number => this.entries[index].id);
      const savedCursor: number = saved.shuffleOrder.indexOf(this.index);
      if (savedCursor >= 0) {
        this.clearAdjacentRounds();
        this.order = saved.shuffleOrder;
        this.cursor = savedCursor;
      } else {
        this.resetOrder();
      }
    }
    this.publish(false);
  }

  replace(songs: Song[], index: number, coverArtId: string, localOnly: boolean = false): void {
    this.entries = songs.map((song: Song): PlaylistEntry => PlaybackQueue.createEntry(song, coverArtId, localOnly));
    this.playNextIds = [];
    this.index = index;
    this.positionMs = 0;
    this.resetOrder();
    this.publish();
  }

  select(index: number, cursorHint: number = -1): void {
    this.index = index;
    this.positionMs = 0;
    this.consumePlayNext(this.entries[index]?.id);
    if (this.mode === 'random') {
      const cursor: number = this.order[cursorHint] === index ? cursorHint : this.order.indexOf(index);
      if (cursor >= 0) {
        this.cursor = cursor;
      } else {
        this.resetOrder();
      }
    }
    this.publish();
  }

  insertNext(song: Song, fallbackCoverArtId: string): void {
    const index: number = Math.max(this.index + 1, 0);
    const entry: PlaylistEntry = PlaybackQueue.createEntry(song, fallbackCoverArtId);
    this.entries = this.entries.slice(0, index).concat(entry, this.entries.slice(index));
    this.playNextIds = this.playNextIds.concat(entry.id);
    if (this.order.length > 0) {
      this.order = ShuffleController.remapAfterInsert(this.order, index, this.cursor);
    }
    this.clearAdjacentRounds();
    this.publish();
  }

  append(songs: Song[], fallbackCoverArtId: string): number {
    const ids: Set<string> = new Set<string>();
    this.entries.forEach((entry: PlaylistEntry): void => { ids.add(entry.song.id); });
    const additions: PlaylistEntry[] = [];
    for (const song of songs) {
      if (!ids.has(song.id)) {
        additions.push(PlaybackQueue.createEntry(song, fallbackCoverArtId));
        ids.add(song.id);
      }
    }
    if (additions.length > 0) {
      if (this.order.length > 0) {
        this.order = ShuffleController.mixAppendedEntries(this.order, this.cursor, additions.length);
      }
      this.entries = this.entries.concat(additions);
      this.clearAdjacentRounds();
      this.publish();
    }
    return additions.length;
  }

  remove(index: number): void {
    const entry: PlaylistEntry | undefined = this.entries[index];
    if (entry === undefined) {
      return;
    }
    const removingCurrent: boolean = this.index === index;
    const selected: number = removingCurrent ? this.replacementIndex() : this.index;
    // Capture the planned order before removing an entry changes its indices.
    const order: number[] = removingCurrent && this.mode === 'random' && selected >= 0 ?
      this.next(false).reshuffleOrder ?? this.order : this.order;
    this.entries = this.entries.slice(0, index).concat(this.entries.slice(index + 1));
    this.index = selected > index ? selected - 1 : selected;
    this.consumePlayNext(entry.id);
    this.clearAdjacentRounds();
    if (removingCurrent || this.index < 0) {
      this.positionMs = 0;
      this.consumePlayNext(this.entries[this.index]?.id);
    }
    if (this.index < 0) {
      this.resetOrder();
    } else if (order.length > 0) {
      this.order = ShuffleController.remapAfterRemove(order, index);
      this.cursor = this.order.indexOf(this.index);
    }
    this.publish();
  }

  replacementIndex(): number {
    if (this.mode === 'random' && this.length > 1) {
      return this.next(false).index;
    }
    const next: number = this.playNextIndex();
    if (next >= 0) {
      return next;
    }
    return this.index + 1 < this.length ? this.index + 1 : this.index - 1;
  }

  setMode(mode: PlaybackMode): boolean {
    if (this.mode === mode) {
      return false;
    }
    this.mode = mode;
    this.resetOrder();
    this.scheduleSave();
    this.onChanged?.();
    return true;
  }

  next(manual: boolean): PlaybackNavResult {
    if (this.index < 0) {
      return { index: 0, shuffleCursor: 0, reshuffleOrder: null };
    }
    const sharePlan: boolean = !manual || this.mode !== 'singleLoop';
    if (sharePlan && this.nextPlan !== null) {
      return this.nextPlan;
    }
    const next: number = this.playNextIndex();
    const plan: PlaybackNavResult = next >= 0 ?
      resolveQueuedPlayback(this.length, this.index, this.mode, this.order, this.cursor, next) :
      resolveNextPlayback(this.length, this.index, this.mode, manual, this.order, this.cursor, this.nextRound);
    if (sharePlan) {
      this.nextPlan = plan;
    }
    return plan;
  }

  previous(): PlaybackNavResult {
    if (this.index < 0) {
      return { index: 0, shuffleCursor: 0, reshuffleOrder: null };
    }
    return resolvePreviousPlayback(this.length, this.index, this.mode, this.order, this.cursor, this.previousRound);
  }

  advance(plan: PlaybackNavResult): void {
    if (this.mode === 'random' && plan.reshuffleOrder !== null && plan.sourceOrder === this.order) {
      if (plan.roundChange === 'forward') {
        this.previousRound = this.order;
        this.nextRound = null;
      } else if (plan.roundChange === 'backward') {
        this.nextRound = this.order;
        this.previousRound = null;
      }
      this.order = plan.reshuffleOrder;
    }
    this.select(plan.index, plan.shuffleCursor);
  }

  clearDisplay(): void {
    this.entries = [];
    this.playNextIds = [];
    this.index = -1;
    this.positionMs = 0;
    this.mode = 'listLoop';
    this.resetOrder();
    this.publish(false);
  }

  updatePosition(positionMs: number, checkpoint: boolean = false): void {
    if (this.index >= 0 && Number.isFinite(positionMs) && positionMs >= 0) {
      this.positionMs = Math.floor(positionMs);
      if (checkpoint || Math.abs(this.positionMs - this.lastCheckpointMs) >= POSITION_CHECKPOINT_MS) {
        this.checkpointPosition();
      }
    }
  }

  checkpointPosition(): void {
    if (this.positionMs !== this.lastCheckpointMs) {
      this.scheduleSave();
    }
  }

  private playNextIndex(): number {
    const id: number | undefined = this.playNextIds[this.playNextIds.length - 1];
    return id === undefined ? -1 : this.indexOfEntry(id);
  }

  private consumePlayNext(id: number | undefined): void {
    if (id === undefined) {
      return;
    }
    const position: number = this.playNextIds.indexOf(id);
    if (position >= 0) {
      this.playNextIds = this.playNextIds.slice(0, position).concat(this.playNextIds.slice(position + 1));
    }
  }

  private clearAdjacentRounds(): void {
    this.previousRound = null;
    this.nextRound = null;
  }

  private resetOrder(): void {
    this.clearAdjacentRounds();
    this.order = this.mode === 'random' && this.index >= 0 ?
      ShuffleController.buildShuffleOrder(this.length, this.index) : [];
    this.cursor = 0;
    this.nextPlan = null;
  }

  private publish(save: boolean = true): void {
    this.nextPlan = null;
    PlaylistStore.publish(new PlaylistSnapshot(this.entries, this.index));
    if (save) {
      this.scheduleSave();
    }
    this.onChanged?.();
  }

  private scheduleSave(): void {
    this.lastCheckpointMs = this.positionMs;
    this.persistence.scheduleSave({
      entries: this.entries, currentIndex: this.index,
      mode: this.mode, shuffleOrder: this.order, playNextIds: this.playNextIds, positionMs: this.positionMs
    });
  }

  private static createEntry(song: Song, fallbackCoverArtId: string, localOnly: boolean = false): PlaylistEntry {
    return { id: PlaybackQueue.nextEntryId++, song, fallbackCoverArtId, localOnly };
  }
}
