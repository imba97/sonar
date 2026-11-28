import { MusicListKind, Song } from '../api/SubsonicTypes';
import { AuthStore, SavedAuth } from '../auth/AuthStore';
import { SubsonicApi } from '../network/api/SubsonicApi';
import { MusicTabSettingsStore } from '../settings/MusicTabSettingsStore';
import { RecentPlayEntry, RecentPlayHistoryStore, RecentPlayRemovalResult } from '../settings/RecentPlayHistoryStore';
import { ListDataSource } from '../ui/layout/ListDataSource';
import { LoadMoreAction, ResultPage, ResultPager } from './ResultPager';
import { MusicAlbumPager } from './MusicAlbumPager';
import { MusicListPage, MusicListSource } from './MusicListSource';
import {
  mergeRecentPageRows, omitRemovedPlays, RecentPageRows, RecentPlayChanges, resolveRecentPlayChanges
} from './RecentPlayRows';
import { ViewRequest, ViewRequestError, ViewRequestGate } from './ViewRequestGate';

const RANDOM_SONGS_SIZE: number = 100;
const SEARCH_SONG_PAGE_SIZE: number = 50;

@Observed
export class MusicViewModel {
  private static readonly session: MusicViewModel = new MusicViewModel();

  kind: MusicListKind = 'random';
  songs: Song[] = [];
  readonly songRows: ListDataSource<Song> = new ListDataSource<Song>();
  searchQuery: string = '';
  isLoading: boolean = false;
  isLoadingMore: boolean = false;
  loadMoreAction: LoadMoreAction = 'none';
  hasMore: boolean = false;
  errorMessage: string = '';
  authExpired: boolean = false;
  private albumPager: MusicAlbumPager = new MusicAlbumPager();
  private searchPager: ResultPager = new ResultPager(SEARCH_SONG_PAGE_SIZE);
  private recentOffset: number = 0;
  private recentPlays: readonly RecentPlayEntry[] = [];
  private pendingRecent: readonly RecentPlayEntry[] | null = null;
  private unsubscribeRecent: (() => void) | null = null;
  private confirmedSongCount: number = 0;
  private randomSongs: Song[] | null = null;
  private kindRestored: boolean = false;
  private readonly requests: ViewRequestGate = new ViewRequestGate();

  static getInstance(): MusicViewModel {
    return MusicViewModel.session;
  }

  get isSearchMode(): boolean {
    return this.searchQuery.length > 0;
  }

  reset(): void {
    this.requests.cancel();
    this.updateSongs([]);
    this.searchQuery = '';
    this.isLoading = false;
    this.resetPagination();
    this.errorMessage = '';
    this.authExpired = false;
    this.randomSongs = null;
    this.kindRestored = false;
  }

  async activate(): Promise<void> {
    if (!this.isLoading && !this.isLoadingMore && this.songs.length === 0 && !this.isSearchMode) {
      await this.loadFirst('');
    }
  }

  async setKind(next: MusicListKind): Promise<void> {
    if (next === this.kind && !this.isSearchMode && (this.isLoading || this.songs.length > 0)) {
      return;
    }
    this.kind = next;
    this.kindRestored = true;
    void MusicTabSettingsStore.getInstance().setKind(next);
    await this.loadFirst('');
  }

  async loadCurrentKind(): Promise<void> {
    const retryAlbumPage: boolean = !this.isSearchMode && this.errorMessage.length > 0 && this.songs.length === 0 &&
      (this.kind === 'newest' || this.kind === 'frequent');
    await this.loadFirst(this.searchQuery, false, retryAlbumPage);
  }

  async reloadRandom(): Promise<ViewRequestError | undefined> {
    if (this.kind !== 'random') {
      return undefined;
    }
    this.kindRestored = true;
    return await this.loadFirst('', true);
  }

  async searchSongs(query: string): Promise<void> {
    await this.loadFirst(query.trim());
  }

  private async loadFirst(query: string, refreshRandom: boolean = false,
    retryAlbumPage: boolean = false): Promise<ViewRequestError | undefined> {
    const request: ViewRequest = this.requests.begin();
    const keepSongs: boolean = refreshRandom && !this.isSearchMode;
    if (!keepSongs) {
      this.updateSongs([]);
    }
    this.searchQuery = query;
    this.isLoading = true;
    this.resetPagination(retryAlbumPage);
    this.errorMessage = '';
    this.authExpired = false;
    let failureResult: ViewRequestError | undefined;
    try {
      if (!this.kindRestored) {
        const settings: MusicTabSettingsStore = MusicTabSettingsStore.getInstance();
        await settings.ensureReady();
        if (!this.requests.isCurrent(request)) {
          return undefined;
        }
        this.kind = settings.getKind();
        this.kindRestored = true;
      }

      if (query.length === 0 && this.kind === 'random') {
        const songs: Song[] = refreshRandom || this.randomSongs === null ?
          await SubsonicApi.getRandomSongs(RANDOM_SONGS_SIZE, request.token) : this.randomSongs;
        if (this.requests.isCurrent(request)) {
          this.randomSongs = songs;
          this.updateSongs(songs);
        }
      } else {
        if (query.length === 0 && this.kind === 'recent') {
          const entries: RecentPlayEntry[] = await this.watchRecent(request.auth);
          if (!this.requests.isCurrent(request)) {
            return undefined;
          }
          this.recentPlays = entries;
        }
        await this.loadPage(request);
      }
    } catch (err) {
      await this.requests.handleError(request, err as Error, (failure: ViewRequestError): void => {
        if (!keepSongs || failure.expired) {
          this.updateSongs([]);
        }
        failureResult = failure;
        this.errorMessage = failure.message;
        this.authExpired = failure.expired;
      });
    } finally {
      if (this.requests.finish(request)) {
        this.isLoading = false;
        this.applyPendingRecent();
      }
    }
    return failureResult;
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
          this.loadMoreAction = this.hasMore ? 'retry' : 'none';
        }
      });
    } finally {
      if (this.requests.finish(request)) {
        this.isLoadingMore = false;
        this.applyPendingRecent();
      }
    }
  }

  private async loadPage(request: ViewRequest): Promise<void> {
    if (this.isSearchMode || this.kind !== 'recent') {
      const page: ResultPage<Song> = this.isSearchMode ?
        await MusicListSource.searchPage(this.searchQuery, this.searchPager, request) :
        await this.albumPager.next(this.kind, request);
      if (this.requests.isCurrent(request)) {
        if (page.items.length > 0) {
          this.updateSongs(this.songs.concat(page.items), true);
        }
        this.hasMore = page.hasMore;
        this.loadMoreAction = page.pauseRequired ? 'continue' : 'none';
      }
      return;
    }
    const offset: number = this.recentOffset;
    const recentPlays: readonly RecentPlayEntry[] = this.recentPlays;
    let page: MusicListPage = await MusicListSource.recentPage(recentPlays, offset, request);
    if (this.requests.isCurrent(request)) {
      if (recentPlays !== this.recentPlays) {
        page = omitRemovedPlays(page, recentPlays, this.recentPlays);
      }
      const rows: RecentPageRows = mergeRecentPageRows(this.songs, this.confirmedSongCount, page, this.recentPlays);
      this.songs = rows.songs;
      this.songRows.updateWithInsertions(rows.songs);
      this.recentOffset = rows.nextOffset;
      this.confirmedSongCount = rows.confirmedSongCount;
      this.hasMore = rows.nextOffset < this.recentPlays.length;
      this.loadMoreAction = page.retryRequired ? 'retry' :
        (rows.songs.length > rows.confirmedSongCount ? 'continue' : 'none');
    }
  }

  private watchRecent(auth: SavedAuth | null): Promise<RecentPlayEntry[]> {
    const store: RecentPlayHistoryStore = RecentPlayHistoryStore.getInstance();
    this.unsubscribeRecent = store.subscribe((entries: readonly RecentPlayEntry[], removed: string | null): void => {
      if (auth !== AuthStore.getInstance().getCredentials()) {
        return;
      }
      if (removed !== null) {
        this.removeRecentRow(removed);
      }
      this.pendingRecent = entries;
      this.applyPendingRecent();
    });
    return store.snapshot();
  }

  private resetPagination(retryAlbumPage: boolean = false): void {
    this.isLoadingMore = false;
    this.loadMoreAction = 'none';
    this.hasMore = false;
    this.searchPager = new ResultPager(SEARCH_SONG_PAGE_SIZE);
    this.albumPager = retryAlbumPage ? this.albumPager : new MusicAlbumPager();
    this.unsubscribeRecent?.();
    this.unsubscribeRecent = null;
    this.recentOffset = 0;
    this.recentPlays = [];
    this.pendingRecent = null;
    this.confirmedSongCount = 0;
  }

  private applyPendingRecent(): void {
    if (this.pendingRecent === null || this.isLoading || this.isLoadingMore) {
      return;
    }
    const entries: readonly RecentPlayEntry[] = this.pendingRecent;
    this.pendingRecent = null;
    const changes: RecentPlayChanges = resolveRecentPlayChanges(this.recentPlays, entries, this.recentOffset);
    for (let index: number = this.songs.length - 1; index >= 0; index--) {
      if (!changes.retained.has(this.songs[index].id)) {
        this.songRows.removeAt(index);
        if (index < this.confirmedSongCount) {
          this.confirmedSongCount--;
        }
      }
    }
    this.songs = this.songRows.prepend(changes.added);
    this.confirmedSongCount += changes.added.length;
    this.recentPlays = entries;
    this.recentOffset = changes.nextOffset;
    this.hasMore = this.recentOffset < entries.length;
    if (!this.hasMore) {
      this.loadMoreAction = 'none';
    }
  }

  private updateSongs(songs: Song[], appendOnly: boolean = false): void {
    this.songs = songs;
    this.songRows.update(songs, appendOnly);
  }

  async removeFromRecent(songId: string): Promise<RecentPlayRemovalResult> {
    const auth: SavedAuth | null = AuthStore.getInstance().getCredentials();
    const result: RecentPlayRemovalResult = await RecentPlayHistoryStore.getInstance().removeSong(songId);
    return auth === AuthStore.getInstance().getCredentials() ? result : 'skipped';
  }

  private removeRecentRow(songId: string): void {
    const historyIndex: number = this.recentPlays.findIndex((entry: RecentPlayEntry): boolean => entry.songId === songId);
    if (historyIndex >= 0) {
      this.recentPlays = this.recentPlays.filter((entry: RecentPlayEntry): boolean => entry.songId !== songId);
      if (historyIndex < this.recentOffset) {
        this.recentOffset--;
      }
      if (this.recentOffset >= this.recentPlays.length) {
        this.hasMore = false;
        this.loadMoreAction = 'none';
      }
    }
    const rowIndex: number = this.songs.findIndex((song: Song): boolean => song.id === songId);
    if (rowIndex >= 0) {
      if (rowIndex < this.confirmedSongCount) {
        this.confirmedSongCount--;
      }
      this.songs = this.songRows.removeAt(rowIndex);
    }
  }
}
