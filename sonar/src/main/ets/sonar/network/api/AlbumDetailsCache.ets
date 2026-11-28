import { AlbumDetailResponse, SubsonicApiError } from '../../api/SubsonicTypes';
import { SavedAuth } from '../../auth/AuthStore';
import { CancelToken } from '../transport/CancelToken';

const ALBUM_DETAILS_TTL_MS: number = 30_000;
const MAX_CACHED_ALBUMS: number = 32;
const MAX_CACHED_ALBUM_TRACKS: number = 512;

interface CachedAlbumDetails {
  readonly response: AlbumDetailResponse;
  readonly expiresAt: number;
}

/** The normalized response is shared. Callers deriving track metadata must copy it before editing. */
export class AlbumDetailsCache {
  private owner: SavedAuth | null = null;
  private entries: Map<string, CachedAlbumDetails> = new Map();
  private readonly now: () => number;

  constructor(now: () => number = (): number => Date.now()) {
    this.now = now;
  }

  clear(): void {
    this.owner = null;
    this.entries = new Map();
  }

  async load(owner: SavedAuth, id: string, cancelToken: CancelToken | undefined,
    fetch: () => Promise<AlbumDetailResponse>): Promise<AlbumDetailResponse> {
    this.requireActive(cancelToken);
    if (this.owner !== owner) {
      this.clear();
      this.owner = owner;
    }
    const entries: Map<string, CachedAlbumDetails> = this.entries;
    const cached: CachedAlbumDetails | undefined = entries.get(id);
    if (cached !== undefined) {
      entries.delete(id);
      if (cached.expiresAt > this.now()) {
        entries.set(id, cached);
        return cached.response;
      }
    }

    const response: AlbumDetailResponse = await fetch();
    this.requireActive(cancelToken);
    if (entries === this.entries && response.album.song.length <= MAX_CACHED_ALBUM_TRACKS) {
      entries.delete(id);
      entries.set(id, { response, expiresAt: this.now() + ALBUM_DETAILS_TTL_MS });
      if (entries.size > MAX_CACHED_ALBUMS) {
        entries.delete(entries.keys().next().value as string);
      }
    }
    return response;
  }

  private requireActive(cancelToken?: CancelToken): void {
    if (cancelToken?.isCancelled) {
      throw new SubsonicApiError(0, 'Request cancelled');
    }
  }
}
