import {
  Album,
  AlbumDetailResponse,
  AlbumListResponse,
  Artist,
  ArtistIndex,
  ArtistsResponse,
  RandomSongsResponse,
  SearchResponse,
  Song,
  SongDetailResponse,
  SubsonicApiError,
  SubsonicEnvelope
} from '../../api/SubsonicTypes';
import { EndpointType, SavedAuth } from '../../auth/AuthStore';
import { Logger } from '../../common/Logger';
import { RandomUtil } from '../../crypto/RandomUtil';
import { Md5Util } from '../../crypto/Md5Util';
import { AuthContext } from '../auth/AuthContext';
import { AlbumDetailsCache } from './AlbumDetailsCache';
import { ScrobbleRequests } from './ScrobbleRequests';
import { SubsonicResponseParser } from './SubsonicResponseParser';
import { SubsonicUrlUtil } from './SubsonicUrlUtil';
import { HttpTransport } from '../transport/HttpTransport';
import { RoutedResponse } from '../transport/HttpTypes';
import { CancelToken } from '../transport/CancelToken';
import { EndpointRouter } from '../routing/EndpointRouter';

interface ArtistIndexContainer {
  index?: ArtistIndex[] | ArtistIndex;
}

interface SingleOrArrayArtistIndex {
  name?: string;
  artist?: Artist[] | Artist;
}

interface EnvelopeRequestOptions {
  profile?: 'json' | 'submit';
  disableFallback?: boolean;
  cancelToken?: CancelToken;
}

interface SearchOptions {
  artistCount?: number;
  albumCount?: number;
  albumOffset?: number;
  songCount?: number;
  songOffset?: number;
  cancelToken?: CancelToken;
}

export class SubsonicApi {
  private static readonly scrobbles: ScrobbleRequests = new ScrobbleRequests();
  private static readonly albumDetails: AlbumDetailsCache = new AlbumDetailsCache();

  static clearAccountRequests(): void {
    SubsonicApi.scrobbles.clear();
    SubsonicApi.albumDetails.clear();
  }
  static toArray<T>(value: T | T[] | undefined): T[] {
    if (value === undefined) {
      return [];
    }
    if (Array.isArray(value)) {
      return value;
    }
    return [value];
  }

  static async buildLoginAuth(remoteUrl: string, localUrl: string | undefined,
    username: string, password: string): Promise<SavedAuth> {
    const salt: string = RandomUtil.generateSalt();
    const token: string = await Md5Util.md5Hex(password + salt);
    return {
      remoteServerUrl: SubsonicUrlUtil.normalizeServerUrl(remoteUrl),
      localServerUrl: localUrl !== undefined ? SubsonicUrlUtil.normalizeServerUrl(localUrl) : undefined,
      activeEndpoint: 'remote',
      username,
      salt,
      token,
      authMode: 'subsonicToken'
    };
  }

  static async pingEndpoint(auth: SavedAuth, endpoint: EndpointType): Promise<void> {
    const url: string = AuthContext.buildRestUrl('ping.view', [], auth, endpoint);
    await HttpTransport.probeRest(url, undefined, endpoint);
  }

  private static async requestEnvelope<T extends SubsonicEnvelope>(api: string,
    extraParams: string[] = [], opts: EnvelopeRequestOptions = {}): Promise<T> {
    const auth: SavedAuth | null = AuthContext.getCredentials();
    if (auth === null) {
      throw new SubsonicApiError(-3, 'Not logged in');
    }
    const profile: 'json' | 'submit' = opts.profile ?? 'json';
    const disableFallback: boolean = opts.disableFallback ?? false;
    const localUrl: string | undefined = auth.localServerUrl;
    const response: RoutedResponse<string> = await HttpTransport.requestWithFallback({
      buildUrl: (ep: EndpointType): string => AuthContext.buildRestUrl(api, extraParams, auth, ep),
      profile: profile,
      disableFallback: disableFallback,
      cancelToken: opts.cancelToken
    });
    if (opts.cancelToken?.isCancelled) {
      throw new SubsonicApiError(0, 'Request cancelled');
    }
    const envelope: T = await SubsonicResponseParser.parseEnvelopeAsync<T>(response.value);
    if (profile === 'json' && response.endpoint === 'local' && opts.cancelToken?.isCancelled !== true) {
      EndpointRouter.recordLocalRead(auth, localUrl);
    }
    return envelope;
  }

  static async getArtists(): Promise<ArtistsResponse> {
    const resp: ArtistsResponse = await SubsonicApi.requestEnvelope<ArtistsResponse>('getArtists.view');
    const artistsBox: ArtistIndexContainer = resp.artists as ArtistIndexContainer;
    const indexValue: ArtistIndex[] | ArtistIndex | undefined = artistsBox.index;
    const normalizedIndex: ArtistIndex[] = SubsonicApi.toArray<ArtistIndex>(indexValue);
    for (let i: number = 0; i < normalizedIndex.length; i++) {
      const item: SingleOrArrayArtistIndex = normalizedIndex[i] as SingleOrArrayArtistIndex;
      const artists: Artist[] | Artist | undefined = item.artist;
      item.artist = SubsonicApi.toArray<Artist>(artists);
      if (item.name === undefined) {
        item.name = '';
      }
    }
    resp.artists.index = normalizedIndex;
    return resp;
  }

  static async getAlbumList2(type: string = 'newest', size: number = 60,
    offset: number = 0, cancelToken?: CancelToken): Promise<AlbumListResponse> {
    const resp: AlbumListResponse = await SubsonicApi.requestEnvelope<AlbumListResponse>('getAlbumList2.view', [
      'type', type, 'size', String(size), 'offset', String(offset)
    ], { cancelToken: cancelToken });
    const rawAlbums: Album[] | Album | undefined = resp.albumList2.album as Album[] | Album | undefined;
    resp.albumList2.album = SubsonicApi.toArray<Album>(rawAlbums);
    return resp;
  }

  static async getRandomSongs(size: number = 100, cancelToken?: CancelToken): Promise<Song[]> {
    const resp: RandomSongsResponse =
      await SubsonicApi.requestEnvelope<RandomSongsResponse>('getRandomSongs.view', [
        'size', String(size)
      ], { cancelToken: cancelToken });
    const rawSongs: Song[] | Song | undefined = resp.randomSongs?.song as Song[] | Song | undefined;
    return SubsonicApi.toArray<Song>(rawSongs);
  }

  static async getAlbum(id: string, cancelToken?: CancelToken): Promise<AlbumDetailResponse> {
    const auth: SavedAuth | null = AuthContext.getCredentials();
    if (auth === null) {
      throw new SubsonicApiError(-3, 'Not logged in');
    }
    return await SubsonicApi.albumDetails.load(auth, id, cancelToken, async (): Promise<AlbumDetailResponse> => {
      const resp: AlbumDetailResponse =
        await SubsonicApi.requestEnvelope<AlbumDetailResponse>('getAlbum.view', ['id', id], { cancelToken });
      const rawSongs: Song[] | Song | undefined = resp.album.song as Song[] | Song | undefined;
      resp.album.song = SubsonicApi.toArray<Song>(rawSongs);
      return resp;
    });
  }

  static async getSong(id: string, cancelToken?: CancelToken): Promise<Song> {
    const resp: SongDetailResponse =
      await SubsonicApi.requestEnvelope<SongDetailResponse>('getSong.view', ['id', id], { cancelToken: cancelToken });
    return resp.song;
  }

  static async search3(query: string, options: SearchOptions = {}): Promise<SearchResponse> {
    const resp: SearchResponse = await SubsonicApi.requestEnvelope<SearchResponse>('search3.view', [
      'query', query,
      'artistCount', String(options.artistCount ?? 20),
      'albumCount', String(options.albumCount ?? 20),
      'albumOffset', String(options.albumOffset ?? 0),
      'songCount', String(options.songCount ?? 20),
      'songOffset', String(options.songOffset ?? 0)
    ], { cancelToken: options.cancelToken });
    if (resp.searchResult3 !== undefined) {
      resp.searchResult3.artist = SubsonicApi.toArray(resp.searchResult3.artist);
      resp.searchResult3.album = SubsonicApi.toArray(resp.searchResult3.album);
      resp.searchResult3.song = SubsonicApi.toArray(resp.searchResult3.song);
    }
    return resp;
  }

  static async reportNowPlaying(songId: string, positionMs: number = 0): Promise<void> {
    const positionSec: number = SubsonicApi.normalizePositionSeconds(positionMs);
    const params: string[] = ['id', songId, 'submission', 'false', 'time', '0'];
    if (positionSec > 0) {
      params.push('position', String(positionSec));
    }
    Logger.debug('SubsonicApi', `scrobble nowPlaying id=${songId} positionSec=${positionSec}`);
    await SubsonicApi.sendScrobble(`nowPlaying:${songId}`, params);
  }

  static async submitScrobble(songId: string, listenedAtEpochMs: number = Date.now()): Promise<void> {
    const normalizedEpochMs: number = SubsonicApi.normalizeEpochMs(listenedAtEpochMs);
    Logger.debug('SubsonicApi', `scrobble submission id=${songId} time=${normalizedEpochMs}`);

    await SubsonicApi.sendScrobble(`submission:${songId}`, [
      'id', songId, 'submission', 'true', 'time', String(normalizedEpochMs)
    ]);
  }

  private static async sendScrobble(key: string, params: string[]): Promise<void> {
    const auth: SavedAuth | null = AuthContext.getCredentials();
    if (auth === null) {
      throw new SubsonicApiError(-3, 'Not logged in');
    }
    await SubsonicApi.scrobbles.share(auth, key, async (): Promise<void> => {
      // A timed out response may already have been written by the server.
      await SubsonicApi.requestEnvelope<SubsonicEnvelope>('scrobble.view', params, {
        profile: 'submit', disableFallback: true
      });
    });
  }

  static async validateLoginRemote(auth: SavedAuth): Promise<void> {
    await EndpointRouter.validateRemoteReachable(auth);
  }

  private static normalizeEpochMs(value: number): number {
    if (!Number.isFinite(value) || value <= 0) {
      return Date.now();
    }
    return Math.floor(value);
  }

  private static normalizePositionSeconds(positionMs: number): number {
    if (!Number.isFinite(positionMs) || positionMs <= 0) {
      return 0;
    }
    return Math.floor(positionMs / 1000);
  }
}
