import { Album } from '../api/SubsonicTypes';
import { ViewRequest } from './ViewRequestGate';

const MAX_PAGES_PER_SCAN: number = 4;

export type LoadMoreAction = 'none' | 'retry' | 'continue';

export interface AlbumPage<T> {
  items: T[];
  hasMore: boolean;
  pauseRequired: boolean;
}

export class AlbumPager {
  private offset: number = 0;
  private readonly seenIds: Set<string> = new Set<string>();
  private readonly pageSize: number;

  constructor(pageSize: number) {
    this.pageSize = pageSize;
  }

  async next<T>(request: ViewRequest, fetch: (offset: number, size: number) => Promise<Album[]>,
    resolve: (albums: Album[]) => Promise<T[]>): Promise<AlbumPage<T>> {
    for (let scanned: number = 0; scanned < MAX_PAGES_PER_SCAN; scanned++) {
      request.requireActive();
      const albums: Album[] = await fetch(this.offset, this.pageSize);
      request.requireActive();
      const batchIds: Set<string> = new Set<string>();
      const unseen: Album[] = albums.filter((album: Album): boolean => {
        if (this.seenIds.has(album.id) || batchIds.has(album.id)) {
          return false;
        }
        batchIds.add(album.id);
        return true;
      });
      const items: T[] = unseen.length > 0 ? await resolve(unseen) : [];
      request.requireActive();
      this.offset += albums.length;
      for (const id of batchIds) {
        this.seenIds.add(id);
      }
      const hasMore: boolean = albums.length >= this.pageSize;
      if (items.length > 0 || !hasMore) {
        return { items, hasMore, pauseRequired: false };
      }
    }
    return { items: [], hasMore: true, pauseRequired: true };
  }
}
