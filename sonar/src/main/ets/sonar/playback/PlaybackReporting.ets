import { Song } from '../api/SubsonicTypes';
import { SubsonicClient } from '../api/SubsonicClient';
import { AuthStore, SavedAuth } from '../auth/AuthStore';
import { Logger } from '../common/Logger';
import { SongMetadataCache } from '../cache/SongMetadataCache';
import { RecentPlayHistoryStore } from '../settings/RecentPlayHistoryStore';

const HEARTBEAT_MS: number = 15_000;
const MIN_TRACK_MS: number = 30_000;
const MAX_THRESHOLD_MS: number = 240_000;

export class PlaybackReporting {
  private readonly auth: SavedAuth;
  private song: Song | null = null;
  private localOnly: boolean = false;
  private generation: number = 0;
  private completed: boolean = false;
  private playedAtMs: number | undefined;
  private historyWrites: Promise<void> = Promise.resolve();
  private reportedStart: boolean = false;
  private heartbeatTimer: number = -1;
  private listenedMs: number = 0;
  private lastPositionMs: number | undefined;

  constructor(auth: SavedAuth) {
    this.auth = auth;
  }

  bindSong(song: Song, localOnly: boolean): void {
    this.song = song;
    this.localOnly = localOnly;
    this.generation++;
    this.completed = false;
    this.playedAtMs = undefined;
    this.reportedStart = false;
    this.listenedMs = 0;
    this.lastPositionMs = undefined;
  }

  restart(): void {
    if (this.song !== null) {
      this.bindSong(this.song, this.localOnly);
    }
  }

  stopPlaying(): void {
    this.lastPositionMs = undefined;
    if (this.heartbeatTimer >= 0) {
      clearInterval(this.heartbeatTimer);
      this.heartbeatTimer = -1;
    }
  }

  onPlaying(positionMs: () => number): void {
    this.lastPositionMs ??= positionMs();
    if (this.localOnly) {
      return;
    }
    if (!this.reportedStart) {
      this.reportedStart = true;
      this.nowPlaying(positionMs());
    }
    if (this.heartbeatTimer < 0) {
      this.heartbeatTimer = setInterval((): void => {
        this.nowPlaying(positionMs());
      }, HEARTBEAT_MS);
    }
  }

  onPositionChanged(positionMs: number): boolean {
    if (this.lastPositionMs !== undefined && positionMs > this.lastPositionMs) {
      this.listenedMs += positionMs - this.lastPositionMs;
      this.lastPositionMs = positionMs;
      return true;
    }
    return false;
  }

  onSeekCompleted(positionMs: number): void {
    if (this.lastPositionMs !== undefined) {
      this.lastPositionMs = positionMs;
    }
  }

  nowPlaying(positionMs: number): void {
    const song: Song | null = this.song;
    if (song !== null && !this.localOnly && this.hasAuth()) {
      void SubsonicClient.getInstance().reportNowPlaying(song.id, positionMs).catch((err: Error): void => {
        Logger.warn('PlaybackReporting', `now playing failed: ${err.message}`);
      });
    }
  }

  async complete(durationMs: number): Promise<void> {
    const song: Song | null = this.song;
    if (song === null || this.completed || !this.hasAuth()) {
      return;
    }
    const duration: number = song.duration > 0 ? song.duration * 1000 : durationMs;
    if (duration > 0 && duration <= MIN_TRACK_MS) {
      return;
    }
    const threshold: number = duration > 0 ? Math.min(Math.floor(duration / 2), MAX_THRESHOLD_MS) : MIN_TRACK_MS;
    if (this.listenedMs < threshold) {
      return;
    }
    const generation: number = this.generation;
    this.completed = true;
    const playedAtMs: number = this.playedAtMs ?? Date.now();
    if (this.playedAtMs === undefined) {
      this.playedAtMs = playedAtMs;
      this.historyWrites = Promise.all([this.historyWrites, this.recordHistory(song, playedAtMs)]).then((): void => {});
    }
    if (this.localOnly) {
      return;
    }
    try {
      await SubsonicClient.getInstance().submitScrobble(song.id, playedAtMs);
    } catch (err) {
      if (generation === this.generation) {
        this.completed = false;
      }
      Logger.warn('PlaybackReporting', `scrobble failed: ${(err as Error).message}`);
    }
  }

  waitForHistory(): Promise<void> {
    return this.historyWrites;
  }

  clear(): void {
    this.stopPlaying();
    this.song = null;
    this.generation++;
  }

  private hasAuth(): boolean {
    return this.auth === AuthStore.getInstance().getCredentials();
  }

  private async recordHistory(song: Song, playedAtMs: number): Promise<void> {
    try {
      SongMetadataCache.put(song, this.auth);
      await RecentPlayHistoryStore.getInstance().recordPlay(song, playedAtMs);
    } catch (err) {
      Logger.warn('PlaybackReporting', `save recent play failed: ${(err as Error).message}`);
    }
  }
}
