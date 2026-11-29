import { Album } from '../api/SubsonicTypes';
import { SubsonicApi } from '../network/api/SubsonicApi';
import { ListDataSource } from '../ui/layout/ListDataSource';
import { LoadMoreAction, ResultPage, ResultPager } from './ResultPager';
import { ViewRequest, ViewRequestError, ViewRequestGate } from './ViewRequestGate';

const PAGE_SIZE: number = 60;

@Observed
export class LibraryViewModel {
  private static readonly session: LibraryViewModel = new LibraryViewModel();

  albums: Album[] = [];
  readonly albumRows: ListDataSource<Album> = new ListDataSource<Album>();
  isLoading: boolean = false;
  isLoadingMore: boolean = false;
  loadMoreAction: LoadMoreAction = 'none';
  hasMore: boolean = false;
  errorMessage: string = '';
  authExpired: boolean = false;
  private firstPageRequested: boolean = false;
  private pager: ResultPager = new ResultPager(PAGE_SIZE);
  private readonly requests: ViewRequestGate = new ViewRequestGate();

  static getInstance(): LibraryViewModel {
    return LibraryViewModel.session;
  }

  reset(): void {
    this.requests.cancel();
    this.updateAlbums([]);
    this.isLoading = false;
    this.isLoadingMore = false;
    this.loadMoreAction = 'none';
    this.hasMore = false;
    this.errorMessage = '';
    this.authExpired = false;
    this.firstPageRequested = false;
    this.pager = new ResultPager(PAGE_SIZE);
  }

  async ensureLoaded(): Promise<void> {
    if (!this.firstPageRequested) {
      await this.reload();
    }
  }

  async reload(): Promise<void> {
    const request: ViewRequest = this.requests.begin();
    this.firstPageRequested = true;
    this.isLoading = true;
    this.isLoadingMore = false;
    this.loadMoreAction = 'none';
    this.hasMore = false;
    this.errorMessage = '';
    this.authExpired = false;
    this.pager = new ResultPager(PAGE_SIZE);
    this.updateAlbums([]);

    try {
      await this.loadPage(request);
    } catch (err) {
      await this.requests.handleError(request, err as Error, (failure: ViewRequestError): void => {
        this.errorMessage = failure.message || '获取专辑失败';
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
      await this.loadPage(request);
    } catch (err) {
      await this.requests.handleError(request, err as Error, (failure: ViewRequestError): void => {
        if (failure.expired) {
          this.authExpired = true;
          this.errorMessage = failure.message;
          this.hasMore = false;
        } else {
          this.loadMoreAction = 'retry';
        }
      });
    } finally {
      if (this.requests.finish(request)) {
        this.isLoadingMore = false;
      }
    }
  }

  private async fetchAlbums(request: ViewRequest, offset: number, size: number): Promise<Album[]> {
    const response = await SubsonicApi.getAlbumList2('newest', size, offset, request.token);
    return response.albumList2.album ?? [];
  }

  private async loadPage(request: ViewRequest): Promise<void> {
    const page: ResultPage<Album> = await this.pager.next<Album, Album>(request,
      (offset: number, size: number): Promise<Album[]> => this.fetchAlbums(request, offset, size),
      (album: Album): string => album.id,
      (albums: Album[]): Promise<Album[]> => Promise.resolve(albums));
    if (this.requests.isCurrent(request)) {
      if (page.items.length > 0) {
        this.updateAlbums(this.albums.concat(page.items), true);
      }
      this.hasMore = page.hasMore;
      this.loadMoreAction = page.pauseRequired ? 'continue' : 'none';
    }
  }

  private updateAlbums(albums: Album[], appendOnly: boolean = false): void {
    this.albums = albums;
    this.albumRows.update(albums, appendOnly);
  }
}
