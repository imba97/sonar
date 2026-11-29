import { Album } from '../api/SubsonicTypes';
import { SavedAuth } from '../auth/AuthStore';
import { SubsonicApi } from '../network/api/SubsonicApi';
import { ListDataSource } from '../ui/layout/ListDataSource';
import { LoadMoreAction, ResultPage, ResultPager } from './ResultPager';
import { ViewRequest, ViewRequestError, ViewRequestGate } from './ViewRequestGate';

const PAGE_SIZE: number = 60;

interface BrowseSnapshot {
  auth: SavedAuth | null;
  albums: Album[];
  nextOffset: number;
  hasMore: boolean;
  loadMoreAction: LoadMoreAction;
}

@Observed
export class LibraryViewModel {
  albums: Album[] = [];
  readonly albumRows: ListDataSource<Album> = new ListDataSource<Album>();
  searchQuery: string = '';
  isLoading: boolean = false;
  isLoadingMore: boolean = false;
  loadMoreAction: LoadMoreAction = 'none';
  hasMore: boolean = false;
  errorMessage: string = '';
  authExpired: boolean = false;
  private firstPageRequested: boolean = false;
  private pager: ResultPager = new ResultPager(PAGE_SIZE);
  private browse: BrowseSnapshot | null = null;
  private readonly requests: ViewRequestGate = new ViewRequestGate();

  get isSearchMode(): boolean {
    return this.searchQuery.length > 0;
  }

  reset(): void {
    this.requests.cancel();
    this.updateAlbums([]);
    this.searchQuery = '';
    this.isLoading = false;
    this.isLoadingMore = false;
    this.loadMoreAction = 'none';
    this.hasMore = false;
    this.errorMessage = '';
    this.authExpired = false;
    this.firstPageRequested = false;
    this.pager = new ResultPager(PAGE_SIZE);
    this.browse = null;
  }

  async ensureLoaded(): Promise<void> {
    if (!this.firstPageRequested) {
      await this.searchAlbums('');
    }
  }

  async searchAlbums(keyword: string): Promise<void> {
    const query: string = keyword.trim();
    const request: ViewRequest = this.requests.begin();
    const restored: BrowseSnapshot | null = query.length === 0 && this.isSearchMode && this.browse?.auth === request.auth ?
      this.browse : null;
    this.firstPageRequested = true;
    this.searchQuery = query;
    this.isLoading = restored === null;
    this.isLoadingMore = false;
    this.loadMoreAction = restored?.loadMoreAction ?? 'none';
    this.hasMore = restored?.hasMore ?? false;
    this.errorMessage = '';
    this.authExpired = false;
    this.pager = restored === null ? new ResultPager(PAGE_SIZE) :
      new ResultPager(PAGE_SIZE, restored.nextOffset, restored.albums.map((album: Album): string => album.id));
    this.updateAlbums(restored?.albums ?? []);
    if (restored !== null) {
      this.requests.finish(request);
      return;
    }
    if (query.length === 0) {
      this.browse = null;
    }

    try {
      await this.loadPage(request, query);
    } catch (err) {
      await this.requests.handleError(request, err as Error, (failure: ViewRequestError): void => {
        this.errorMessage = failure.message || (query.length > 0 ? '搜索专辑失败' : '获取专辑失败');
        this.authExpired = failure.expired;
      });
    } finally {
      if (this.requests.finish(request)) {
        this.isLoading = false;
      }
    }
  }

  async loadMore(manual: boolean = false): Promise<void> {
    if (this.isLoading || this.isLoadingMore || !this.hasMore || (this.loadMoreAction !== 'none' && !manual)) {
      return;
    }
    const request: ViewRequest = this.requests.begin();
    this.isLoadingMore = true;
    this.loadMoreAction = 'none';
    try {
      await this.loadPage(request, this.searchQuery);
    } catch (err) {
      await this.requests.handleError(request, err as Error, (failure: ViewRequestError): void => {
        if (failure.expired) {
          this.authExpired = true;
          this.errorMessage = failure.message;
          this.hasMore = false;
        } else {
          this.loadMoreAction = 'retry';
          if (!this.isSearchMode && this.browse !== null) {
            this.browse.nextOffset = this.pager.nextOffset;
            this.browse.loadMoreAction = 'retry';
          }
        }
      });
    } finally {
      if (this.requests.finish(request)) {
        this.isLoadingMore = false;
      }
    }
  }

  private async fetchAlbums(request: ViewRequest, query: string, offset: number, size: number): Promise<Album[]> {
    if (query.length > 0) {
      const response = await SubsonicApi.search3(query, {
        artistCount: 0, albumCount: size, albumOffset: offset, songCount: 0, cancelToken: request.token
      });
      return response.searchResult3?.album ?? [];
    }
    const response = await SubsonicApi.getAlbumList2('newest', size, offset, request.token);
    return response.albumList2.album ?? [];
  }

  private async loadPage(request: ViewRequest, query: string): Promise<void> {
    const page: ResultPage<Album> = await this.pager.next<Album, Album>(request,
      (offset: number, size: number): Promise<Album[]> => this.fetchAlbums(request, query, offset, size),
      (album: Album): string => album.id,
      (albums: Album[]): Promise<Album[]> => Promise.resolve(albums));
    if (this.requests.isCurrent(request)) {
      if (page.items.length > 0) {
        this.updateAlbums(this.albums.concat(page.items), true);
      }
      this.hasMore = page.hasMore;
      this.loadMoreAction = page.pauseRequired ? 'continue' : 'none';
      if (query.length === 0) {
        this.browse = {
          auth: request.auth, albums: this.albums, nextOffset: this.pager.nextOffset,
          hasMore: this.hasMore, loadMoreAction: this.loadMoreAction
        };
      }
    }
  }

  private updateAlbums(albums: Album[], appendOnly: boolean = false): void {
    this.albums = albums;
    this.albumRows.update(albums, appendOnly);
  }
}
