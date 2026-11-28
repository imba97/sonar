import { Song } from '../api/SubsonicTypes';

export type PlaybackMode = 'listLoop' | 'singleLoop' | 'random';

export type PlaybackPhase = 'idle' | 'loading' | 'playing' | 'paused' | 'error';

@Observed
export class NowPlayingTrack {
  readonly id: string;
  readonly title: string;
  readonly artist: string;
  readonly album: string;
  readonly coverArtId: string;
  readonly durationMs: number;

  constructor(id: string, title: string, artist: string, album: string, coverArtId: string, durationMs: number) {
    this.id = id;
    this.title = title;
    this.artist = artist;
    this.album = album;
    this.coverArtId = coverArtId;
    this.durationMs = durationMs;
  }

  matches(other: NowPlayingTrack | null): boolean {
    return other !== null && this.id === other.id && this.title === other.title && this.artist === other.artist &&
      this.album === other.album && this.coverArtId === other.coverArtId && this.durationMs === other.durationMs;
  }
}

@Observed
export class PlaybackDisplayState {
  readonly track: NowPlayingTrack | null;
  readonly phase: PlaybackPhase;
  /** 封面 revision，CoverCache 异步加载后递增以触发 UI 刷新 */
  readonly coverRevision: number;
  /** 弱网 / 切网 rebuffer：phase 仍为 playing，进度冻结 */
  readonly isBuffering: boolean;
  /**
   * 封面异步解码中（in-flight）。与 phase/buffering 解耦：
   * playing 中切歌时，封面未就绪但 phase=playing，进度条不应被冻结，
   * 因此用独立标志驱动"占位封面+spinner"。
   */
  readonly coverLoading: boolean;

  constructor(
    track: NowPlayingTrack | null,
    phase: PlaybackPhase,
    coverRevision: number,
    isBuffering: boolean = false,
    coverLoading: boolean = false
  ) {
    this.track = track;
    this.phase = phase;
    this.coverRevision = coverRevision;
    this.isBuffering = isBuffering;
    this.coverLoading = coverLoading;
  }

  static idle(): PlaybackDisplayState {
    return new PlaybackDisplayState(null, 'idle', 0);
  }

  get showMiniPlayer(): boolean {
    return this.track !== null;
  }

  isPlaying(): boolean {
    return this.phase === 'playing';
  }

  hasFailed(): boolean {
    return this.phase === 'error' && !this.isBuffering;
  }

  canSeek(): boolean {
    return this.track !== null && this.track.durationMs > 0 && !this.isBuffering &&
      (this.phase === 'playing' || this.phase === 'paused');
  }

  isCoverLoading(): boolean {
    return !this.hasFailed() && (this.phase === 'loading' || this.isBuffering || this.coverLoading);
  }

  isProgressFrozen(): boolean {
    return this.phase === 'loading' || this.isBuffering;
  }
}

@Observed
export class PlaybackSnapshot {
  readonly display: PlaybackDisplayState;
  readonly positionMs: number;
  readonly mode: PlaybackMode;

  constructor(display: PlaybackDisplayState, positionMs: number, mode: PlaybackMode) {
    this.display = display;
    this.positionMs = positionMs;
    this.mode = mode;
  }

  static idle(): PlaybackSnapshot {
    return new PlaybackSnapshot(PlaybackDisplayState.idle(), 0, 'listLoop');
  }
}

export function buildNowPlayingTrack(song: Song, fallbackCoverArtId: string = ''): NowPlayingTrack {
  const durationMs: number = song.duration > 0 ? song.duration * 1000 : 0;
  return new NowPlayingTrack(
    song.id,
    song.title,
    song.artist,
    song.album,
    song.coverArt || fallbackCoverArtId,
    durationMs
  );
}
