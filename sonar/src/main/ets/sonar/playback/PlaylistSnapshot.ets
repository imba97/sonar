import { Song } from '../api/SubsonicTypes';

export interface PlaylistEntry {
  readonly id: number;
  readonly song: Song;
  readonly fallbackCoverArtId: string;
  readonly localOnly: boolean;
}

@Observed
export class PlaylistSnapshot {
  readonly entries: PlaylistEntry[];
  readonly currentIndex: number;

  constructor(entries: PlaylistEntry[], currentIndex: number) {
    this.entries = entries;
    this.currentIndex = currentIndex;
  }

  static empty(): PlaylistSnapshot {
    return new PlaylistSnapshot([], -1);
  }
}
