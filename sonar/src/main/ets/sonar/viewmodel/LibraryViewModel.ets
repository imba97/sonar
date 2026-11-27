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
      let albums: Album[];
      if (query.length > 0) {
        const response = await SubsonicApi.search3(query, 0, PAGE_SIZE, 0, request.token);
        albums = response.searchResult3?.album ?? [];
      } else {
        const response = await SubsonicApi.getAlbumList2(type, PAGE_SIZE, 0, request.token);
        albums = response.albumList2.album ?? [];
      }
      if (this.requests.isCurrent(request)) {
        this.updateAlbums(albums);
        this.offset = albums.length;
        this.hasMore = query.length === 0 && type === 'newest' && albums.length >= PAGE_SIZE;
      }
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
    const offset: number = this.offset;
    this.isLoadingMore = true;
    this.loadMoreFailed = false;
    try {
      const response = await SubsonicApi.getAlbumList2('newest', PAGE_SIZE, offset, request.token);
      if (this.requests.isCurrent(request)) {
        const albums: Album[] = response.albumList2.album ?? [];
        this.updateAlbums(this.albums.concat(albums), true);
        this.offset = offset + albums.length;
        this.hasMore = albums.length >= PAGE_SIZE;
      }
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

  private updateAlbums(albums: Album[], appendOnly: boolean = false): void {
    this.albums = albums;
    this.albumRows.update(albums, appendOnly);
  }
}
