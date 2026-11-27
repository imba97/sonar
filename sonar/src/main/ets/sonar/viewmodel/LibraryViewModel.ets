import { Album } from '../api/SubsonicTypes';
import { SubsonicApi } from '../network/api/SubsonicApi';
import { ListDataSource } from '../ui/layout/ListDataSource';
import { ViewRequest, ViewRequestError, ViewRequestGate } from './ViewRequestGate';

const PAGE_SIZE: number = 60;

@Observed
export class LibraryViewModel {
  albums: Album[] = [];
  readonly albumRows: ListDataSource<Album> = new ListDataSource<Album>();
  searchQuery: string = '';
  isSearchMode: boolean = false;
  isLoading: boolean = false;
  isLoadingMore: boolean = false;
  loadMoreFailed: boolean = false;
  hasMore: boolean = false;
  errorMessage: string = '';
  authExpired: boolean = false;
  private offset: number = 0;
  private readonly requests: ViewRequestGate = new ViewRequestGate();

  reset(): void {
    this.requests.cancel();
    this.updateAlbums([]);
    this.searchQuery = '';
    this.isSearchMode = false;
    this.isLoading = false;
    this.isLoadingMore = false;
    this.loadMoreFailed = false;
    this.hasMore = false;
    this.errorMessage = '';
    this.authExpired = false;
    this.offset = 0;
  }

  async loadNewest(): Promise<void> {
    await this.loadFirst('', 'newest');
  }

  async loadRandom(): Promise<void> {
    await this.loadFirst('', 'random');
  }

  async searchAlbums(query: string): Promise<void> {
    await this.loadFirst(query.trim(), 'newest');
  }

  private async loadFirst(query: string, type: string): Promise<void> {
    const request: ViewRequest = this.requests.begin();
    this.updateAlbums([]);
    this.searchQuery = query;
    this.isSearchMode = query.length > 0;
    this.isLoading = true;
    this.isLoadingMore = false;
    this.loadMoreFailed = false;
    this.hasMore = false;
    this.errorMessage = '';
    this.authExpired = false;
    this.offset = 0;

    try {
      await this.loadPage(request, query, type, 0);
    } catch (err) {
      await this.requests.handleError(request, err as Error, (failure: ViewRequestError): void => {
        this.errorMessage = failure.message;
        this.authExpired = failure.expired;
      });
    } finally {
      if (this.requests.finish(request)) {
        this.isLoading = false;
      }
    }
  }

  async loadMore(retry: boolean = false): Promise<void> {
    if (this.isLoading || this.isLoadingMore || !this.hasMore || (this.loadMoreFailed && !retry)) {
      return;
    }
    const request: ViewRequest = this.requests.begin();
    this.isLoadingMore = true;
    this.loadMoreFailed = false;
    try {
      await this.loadPage(request, this.searchQuery, 'newest', this.offset);
    } catch (err) {
      await this.requests.handleError(request, err as Error, (failure: ViewRequestError): void => {
        if (failure.expired) {
          this.authExpired = true;
          this.errorMessage = failure.message;
          this.hasMore = false;
        } else {
          this.loadMoreFailed = true;
        }
      });
    } finally {
      if (this.requests.finish(request)) {
        this.isLoadingMore = false;
      }
    }
  }

  private async loadPage(request: ViewRequest, query: string, type: string, offset: number): Promise<void> {
    let albums: Album[];
    if (query.length > 0) {
      const response = await SubsonicApi.search3(query, {
        artistCount: 0, albumCount: PAGE_SIZE, albumOffset: offset, songCount: 0, cancelToken: request.token
      });
      albums = response.searchResult3?.album ?? [];
    } else {
      const response = await SubsonicApi.getAlbumList2(type, PAGE_SIZE, offset, request.token);
      albums = response.albumList2.album ?? [];
    }
    if (!this.requests.isCurrent(request)) {
      return;
    }

    const previous: Album[] = offset === 0 ? [] : this.albums;
    const seen: Set<string> = new Set<string>(previous.map((album: Album): string => album.id));
    const added: Album[] = albums.filter((album: Album): boolean => {
      const isNew: boolean = !seen.has(album.id);
      seen.add(album.id);
      return isNew;
    });
    this.updateAlbums(previous.concat(added), offset > 0);
    this.offset = offset + albums.length;
    this.hasMore = type === 'newest' && albums.length >= PAGE_SIZE && added.length > 0;
  }

  private updateAlbums(albums: Album[], appendOnly: boolean = false): void {
    this.albums = albums;
    this.albumRows.update(albums, appendOnly);
  }
}
