import { Album, MusicListKind, Song, SubsonicApiError } from '../api/SubsonicTypes';
import { SubsonicApi } from '../network/api/SubsonicApi';
import { SubsonicResponseParser } from '../network/api/SubsonicResponseParser';
import { ResultPage, ResultPager } from './ResultPager';
import { ViewRequest } from './ViewRequestGate';

const ALBUM_PAGE_SIZE: number = 12;
const ALBUM_DETAIL_CONCURRENCY: number = 4;

export interface MusicAlbumPageSource {
  list: (type: string, offset: number, size: number, request: ViewRequest) => Promise<Album[]>;
  tracks: (album: Album, request: ViewRequest) => Promise<Song[]>;
}

export class MusicAlbumPager {
  private static readonly source: MusicAlbumPageSource = {
    list: async (type: string, offset: number, size: number, request: ViewRequest): Promise<Album[]> => {
      const response = await SubsonicApi.getAlbumList2(type, size, offset, request.token);
      return response.albumList2.album ?? [];
    },
    tracks: (album: Album, request: ViewRequest): Promise<Song[]> => MusicAlbumPager.fetchTracks(album, request)
  };
  private readonly pager: ResultPager = new ResultPager(ALBUM_PAGE_SIZE);
  private readonly seenSongs: Set<string> = new Set<string>();
  private confirmedSongs: Song[] = [];
  private pendingOffset: number = -1;
  private pendingAlbums: Album[] = [];
  private readonly albumTracks: Map<string, Song[]> = new Map<string, Song[]>();
  private readonly source: MusicAlbumPageSource;

  constructor(source: MusicAlbumPageSource = MusicAlbumPager.source) {
    this.source = source;
  }

  async next(kind: MusicListKind, request: ViewRequest, publish: (songs: Song[]) => void): Promise<ResultPage<Song>> {
    const type: string = kind === 'frequent' ? 'frequent' : 'newest';
    const page: ResultPage<Song> = await this.pager.next<Album, Song>(request,
      (offset: number, size: number): Promise<Album[]> => this.fetchAlbums(type, offset, size, request),
      (album: Album): string => album.id,
      (albums: Album[]): Promise<Song[]> => this.loadTracks(albums, kind, request, publish));
    request.requireActive();
    this.clearPending();
    for (const song of page.items) {
      this.seenSongs.add(song.id);
    }
    this.confirmedSongs = this.confirmedSongs.concat(page.items);
    return page;
  }

  private async fetchAlbums(type: string, offset: number, size: number, request: ViewRequest): Promise<Album[]> {
    if (offset !== this.pendingOffset) {
      this.clearPending();
      const albums: Album[] = await this.source.list(type, offset, size, request);
      request.requireActive();
      this.pendingAlbums = albums;
      this.pendingOffset = offset;
    }
    return this.pendingAlbums;
  }

  private clearPending(): void {
    this.pendingOffset = -1;
    this.pendingAlbums = [];
    this.albumTracks.clear();
  }

  private async loadTracks(albums: Album[], kind: MusicListKind, request: ViewRequest,
    publish: (songs: Song[]) => void): Promise<Song[]> {
    const missing: Album[] = albums.filter((album: Album): boolean => !this.albumTracks.has(album.id));
    let next: number = 0;
    let stopped: boolean = false;
    const failures: Error[] = [];
    const worker = async (): Promise<void> => {
      while (!stopped && next < missing.length) {
        request.requireActive();
        const album: Album = missing[next++];
        try {
          const tracks: Song[] = await this.source.tracks(album, request);
          request.requireActive();
          this.albumTracks.set(album.id, tracks);
          publish(this.confirmedSongs.concat(this.pageSongs(albums, kind)));
        } catch (err) {
          const error: Error = err as Error;
          if (request.token.isCancelled ||
            (error instanceof SubsonicApiError && SubsonicResponseParser.isAuthError(error))) {
            stopped = true;
            throw error;
          }
          failures.push(error);
        }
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
    if (failures.length > 0) {
      throw failures[0];
    }
    return this.pageSongs(albums, kind);
  }

  private pageSongs(albums: Album[], kind: MusicListKind): Song[] {
    const newSongs: Map<string, Song> = new Map<string, Song>();
    for (const album of albums) {
      for (const song of this.albumTracks.get(album.id) ?? []) {
        if (!this.seenSongs.has(song.id) && !newSongs.has(song.id)) {
          newSongs.set(song.id, song);
        }
      }
    }
    const songs: Song[] = Array.from(newSongs.values());
    if (kind === 'frequent') {
      songs.sort((left: Song, right: Song): number => (right.playCount ?? 0) - (left.playCount ?? 0));
    }
    return songs;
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
