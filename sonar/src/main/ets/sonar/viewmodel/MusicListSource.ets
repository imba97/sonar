import { Album, MusicListKind, Song } from '../api/SubsonicTypes';
import { AuthStore } from '../auth/AuthStore';
import { SongMetadataCache } from '../cache/SongMetadataCache';
import { SubsonicApi } from '../network/api/SubsonicApi';
import { RecentPlayHistoryStore } from '../settings/RecentPlayHistoryStore';
import { ViewRequest } from './ViewRequestGate';

const RECENT_PAGE_SIZE: number = 60;
const ALBUM_BATCH_SIZE: number = 12;

export interface MusicListPage {
  songs: Song[];
  nextOffset: number;
  hasMore: boolean;
}

export class MusicListSource {
  static async page(kind: MusicListKind, offset: number, request: ViewRequest): Promise<MusicListPage> {
    if (kind === 'recent') {
      const history: RecentPlayHistoryStore = RecentPlayHistoryStore.getInstance();
      await history.ensureReady();
      MusicListSource.requireCurrent(request);
      const ids: string[] = history.listSongIds(offset, RECENT_PAGE_SIZE);
      const total: number = history.totalCount();
      const songs: Song[] = await SongMetadataCache.getMany(ids, request.token);
      const nextOffset: number = offset + ids.length;
      return { songs: songs, nextOffset: nextOffset, hasMore: nextOffset < total };
    }

    const type: string = kind === 'frequent' ? 'frequent' : 'newest';
    const response = await SubsonicApi.getAlbumList2(type, ALBUM_BATCH_SIZE, offset, request.token);
    MusicListSource.requireCurrent(request);
    const albums: Album[] = response.albumList2.album ?? [];
    const songLists: Song[][] = await Promise.all(albums.map(async (album: Album): Promise<Song[]> => {
      const detail = await SubsonicApi.getAlbum(album.id, request.token);
      const songs: Song[] = detail.album.song ?? [];
      const cover: string = album.coverArt ?? detail.album.coverArt ?? '';
      for (const song of songs) {
        if (!song.coverArt && cover.length > 0) {
          song.coverArt = cover;
        }
      }
      return songs;
    }));

    const songs: Song[] = MusicListSource.merge([], songLists.flat());
    if (kind === 'frequent') {
      songs.sort((left: Song, right: Song): number => (right.playCount ?? 0) - (left.playCount ?? 0));
    }
    return { songs: songs, nextOffset: offset + albums.length, hasMore: albums.length >= ALBUM_BATCH_SIZE };
  }

  static merge(current: Song[], additional: Song[]): Song[] {
    const merged: Song[] = current.slice();
    const seen: Set<string> = new Set<string>(current.map((song: Song): string => song.id));
    for (const song of additional) {
      if (!seen.has(song.id)) {
        seen.add(song.id);
        merged.push(song);
      }
    }
    return merged;
  }

  private static requireCurrent(request: ViewRequest): void {
    if (request.token.isCancelled || request.auth !== AuthStore.getInstance().getCredentials()) {
      throw new Error('Request cancelled');
    }
  }
}
