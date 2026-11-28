import { Album, MusicListKind, Song } from '../api/SubsonicTypes';
import { SubsonicApi } from '../network/api/SubsonicApi';
import { SubsonicResponseParser } from '../network/api/SubsonicResponseParser';
import { ResultPage, ResultPager } from './ResultPager';
import { ViewRequest } from './ViewRequestGate';

const ALBUM_PAGE_SIZE: number = 12;
const ALBUM_DETAIL_CONCURRENCY: number = 4;

export class MusicAlbumPager {
  private readonly pager: ResultPager = new ResultPager(ALBUM_PAGE_SIZE);
  private readonly seenSongs: Set<string> = new Set<string>();
  private pendingOffset: number = -1;
  private pendingAlbums: Album[] = [];
  private readonly albumTracks: Map<string, Song[]> = new Map<string, Song[]>();

  async next(kind: MusicListKind, request: ViewRequest): Promise<ResultPage<Song>> {
    const type: string = kind === 'frequent' ? 'frequent' : 'newest';
    const page: ResultPage<Song> = await this.pager.next<Album, Song>(request,
      (offset: number, size: number): Promise<Album[]> => this.fetchAlbums(type, offset, size, request),
      (album: Album): string => album.id,
      (albums: Album[]): Promise<Song[]> => this.loadTracks(albums, request));
    request.requireActive();
    this.clearPending();
    for (const song of page.items) {
      this.seenSongs.add(song.id);
    }
    if (kind === 'frequent') {
      page.items.sort((left: Song, right: Song): number => (right.playCount ?? 0) - (left.playCount ?? 0));
    }
    return page;
  }

  private async fetchAlbums(type: string, offset: number, size: number, request: ViewRequest): Promise<Album[]> {
    if (offset !== this.pendingOffset) {
      this.clearPending();
      const response = await SubsonicApi.getAlbumList2(type, size, offset, request.token);
      request.requireActive();
      this.pendingAlbums = response.albumList2.album ?? [];
      this.pendingOffset = offset;
    }
    return this.pendingAlbums;
  }

  private clearPending(): void {
    this.pendingOffset = -1;
    this.pendingAlbums = [];
    this.albumTracks.clear();
  }

  private async loadTracks(albums: Album[], request: ViewRequest): Promise<Song[]> {
    const missing: Album[] = albums.filter((album: Album): boolean => !this.albumTracks.has(album.id));
    let next: number = 0;
    let stopped: boolean = false;
    const worker = async (): Promise<void> => {
      try {
        while (!stopped && next < missing.length) {
          request.requireActive();
          const album: Album = missing[next++];
          const tracks: Song[] = await MusicAlbumPager.fetchTracks(album, request);
          request.requireActive();
          this.albumTracks.set(album.id, tracks);
        }
      } catch (err) {
        stopped = true;
        throw err as Error;
      }
    };
    const workers: Promise<void>[] = [];
    const count: number = Math.min(ALBUM_DETAIL_CONCURRENCY, missing.length);
    for (let index: number = 0; index < count; index++) {
      workers.push(worker());
    }
    try {
      await Promise.all(workers);
      request.requireActive();
    } catch (err) {
      // Keep completed albums for the retry and cancel its unfinished requests.
      request.token.cancel();
      throw err as Error;
    }
    const newSongs: Map<string, Song> = new Map<string, Song>();
    for (const album of albums) {
      for (const song of this.albumTracks.get(album.id) ?? []) {
        if (!this.seenSongs.has(song.id) && !newSongs.has(song.id)) {
          newSongs.set(song.id, song);
        }
      }
    }
    return Array.from(newSongs.values());
  }

  private static async fetchTracks(album: Album, request: ViewRequest): Promise<Song[]> {
    try {
      const detail = await SubsonicApi.getAlbum(album.id, request.token);
      const tracks: Song[] = detail.album.song ?? [];
      const cover: string = album.coverArt ?? detail.album.coverArt ?? '';
      return cover.length === 0 ? tracks :
        tracks.map((song: Song): Song => song.coverArt ? song : MusicAlbumPager.withCoverArt(song, cover));
    } catch (err) {
      if (SubsonicResponseParser.isNotFound(err as Error)) {
        return [];
      }
      throw err as Error;
    }
  }

  private static withCoverArt(song: Song, coverArt: string): Song {
    return {
      id: song.id, parent: song.parent, isDir: song.isDir, title: song.title, album: song.album, artist: song.artist,
      track: song.track, year: song.year, genre: song.genre, coverArt, albumId: song.albumId, size: song.size,
      contentType: song.contentType, suffix: song.suffix, duration: song.duration, bitRate: song.bitRate,
      path: song.path, playCount: song.playCount, created: song.created, starred: song.starred
    };
  }
}
