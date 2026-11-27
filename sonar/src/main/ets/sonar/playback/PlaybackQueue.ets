import { Song } from '../api/SubsonicTypes';
import { resolveNextPlayback, resolvePreviousPlayback, PlaybackNavResult } from './PlaybackModeResolver';
import { PlaybackMode } from './PlaybackSnapshot';
import { PlaylistPersistence } from './PlaylistPersistence';
import { PlaylistSnapshot } from './PlaylistSnapshot';
import { PlaylistStore } from './PlaylistStore';
import { ShuffleController } from './ShuffleController';

export class PlaybackQueue {
  private songs: Song[] = [];
  private index: number = -1;
  private mode: PlaybackMode = 'listLoop';
  private order: number[] = [];
  private cursor: number = 0;
  private revision: number = 0;
  private nextPlan: PlaybackNavResult | null = null;
  private albumCoverId: string = '';
  private readonly persistence: PlaylistPersistence;

  constructor(persistence: PlaylistPersistence) {
    this.persistence = persistence;
  }

  get length(): number { return this.songs.length; }
  get currentIndex(): number { return this.index; }
  get playbackMode(): PlaybackMode { return this.mode; }
  get albumCoverArtId(): string { return this.albumCoverId; }

  current(): Song | null {
    return this.at(this.index);
  }

  at(index: number): Song | null {
    return this.songs[index] ?? null;
  }

  async restore(): Promise<void> {
    const saved = await this.persistence.load();
    if (saved !== null) {
      this.songs = saved.songs;
      this.index = saved.currentIndex;
      this.albumCoverId = saved.albumCoverArtId;
    }
    this.publish(false);
  }

  replace(songs: Song[], index: number, coverArtId: string): void {
    this.songs = songs.slice();
    this.index = index;
    this.albumCoverId = coverArtId;
    this.resetOrder();
    this.publish();
  }

  select(index: number): void {
    this.index = index;
    if (this.mode === 'random') {
      const cursor: number = this.order.indexOf(index);
      if (cursor >= 0) {
        this.cursor = cursor;
      } else {
        this.resetOrder();
      }
    }
    this.publish();
  }

  insertNext(song: Song): void {
    const index: number = Math.max(this.index + 1, 0);
    this.songs = this.songs.slice(0, index).concat(song, this.songs.slice(index));
    if (this.order.length > 0) {
      this.order = ShuffleController.remapAfterInsert(this.order, index, this.cursor);
    }
    this.publish();
  }

  append(songs: Song[]): number {
    const ids: Set<string> = new Set<string>();
    this.songs.forEach((song: Song): void => { ids.add(song.id); });
    const additions: Song[] = [];
    for (const song of songs) {
      if (!ids.has(song.id)) {
        additions.push(song);
        ids.add(song.id);
      }
    }
    if (additions.length > 0) {
      if (this.order.length > 0) {
        for (let i: number = 0; i < additions.length; i++) {
          this.order.push(this.songs.length + i);
        }
      }
      this.songs = this.songs.concat(additions);
      this.publish();
    }
    return additions.length;
  }

  remove(index: number): void {
    if (this.at(index) === null) {
      return;
    }
    const removingCurrent: boolean = this.index === index;
    this.songs = this.songs.slice(0, index).concat(this.songs.slice(index + 1));
    if (this.index > index || this.index >= this.songs.length) {
      this.index--;
    }
    if (removingCurrent || this.index < 0) {
      this.resetOrder();
    } else if (this.order.length > 0) {
      this.order = ShuffleController.remapAfterRemove(this.order, index);
      this.cursor = this.order.indexOf(this.index);
    }
    this.publish();
  }

  setMode(mode: PlaybackMode): PlaybackMode {
    if (this.mode !== mode) {
      this.mode = mode;
      this.resetOrder();
    }
    return this.mode;
  }

  toggleMode(): PlaybackMode {
    const next: PlaybackMode = this.mode === 'listLoop' ? 'singleLoop' :
      this.mode === 'singleLoop' ? 'random' : 'listLoop';
    return this.setMode(next);
  }

  next(manual: boolean): PlaybackNavResult {
    if (this.index < 0) {
      return { index: 0, shuffleCursor: 0, reshuffleOrder: null };
    }
    if (!manual && this.nextPlan !== null) {
      return this.nextPlan;
    }
    const plan: PlaybackNavResult =
      resolveNextPlayback(this.length, this.index, this.mode, manual, this.order, this.cursor);
    if (!manual) {
      this.nextPlan = plan;
    }
    return plan;
  }

  previous(): PlaybackNavResult {
    if (this.index < 0) {
      return { index: 0, shuffleCursor: 0, reshuffleOrder: null };
    }
    return resolvePreviousPlayback(this.length, this.index, this.mode, this.order, this.cursor);
  }

  advance(plan: PlaybackNavResult): void {
    this.index = plan.index;
    if (plan.reshuffleOrder !== null) {
      this.order = plan.reshuffleOrder;
    }
    this.cursor = plan.shuffleCursor;
    this.publish();
  }

  clearDisplay(): void {
    this.songs = [];
    this.index = -1;
    this.mode = 'listLoop';
    this.albumCoverId = '';
    this.resetOrder();
    this.publish(false);
  }

  private resetOrder(): void {
    this.order = this.mode === 'random' && this.index >= 0 ?
      ShuffleController.buildShuffleOrder(this.length, this.index) : [];
    this.cursor = 0;
    this.nextPlan = null;
  }

  private publish(save: boolean = true): void {
    this.nextPlan = null;
    this.revision++;
    PlaylistStore.publish(new PlaylistSnapshot(this.songs, this.index, this.revision));
    if (save) {
      this.persistence.scheduleSave(this.songs, this.index, this.albumCoverId);
    }
  }
}
