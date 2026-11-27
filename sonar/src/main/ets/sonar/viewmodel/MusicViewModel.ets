import { MusicListKind, Song } from '../api/SubsonicTypes';
import { AuthStore, SavedAuth } from '../auth/AuthStore';
import { SubsonicApi } from '../network/api/SubsonicApi';
import { MusicTabSettingsStore } from '../settings/MusicTabSettingsStore';
import { RecentPlayEntry, RecentPlayHistoryStore, RecentPlayRemovalResult } from '../settings/RecentPlayHistoryStore';
import { ListDataSource } from '../ui/layout/ListDataSource';
import { MusicListPage, MusicListSource } from './MusicListSource';
import { ViewRequest, ViewRequestError, ViewRequestGate } from './ViewRequestGate';

const RANDOM_SONGS_SIZE: number = 100;
const SEARCH_SONGS_SIZE: number = 50;

@Observed
export class MusicViewModel {
  private static readonly session: MusicViewModel = new MusicViewModel();

  kind: MusicListKind = 'random';
  songs: Song[] = [];
  readonly songRows: ListDataSource<Song> = new ListDataSource<Song>();
  searchQuery: string = '';
  isSearchMode: boolean = false;
  isLoading: boolean = false;
  isLoadingMore: boolean = false;
  loadMoreFailed: boolean = false;
  hasMore: boolean = false;
  errorMessage: string = '';
  authExpired: boolean = false;
  private offset: number = 0;
  private recentPlays: RecentPlayEntry[] = [];
  private confirmedSongCount: number = 0;
  private randomSongs: Song[] | null = null;
  private kindRestored: boolean = false;
  private readonly requests: ViewRequestGate = new ViewRequestGate();

  static getInstance(): MusicViewModel {
    return MusicViewModel.session;
  }

  reset(): void {
    this.requests.cancel();
    this.updateSongs([]);
    this.searchQuery = '';
    this.isSearchMode = false;
    this.isLoading = false;
    this.isLoadingMore = false;
    this.loadMoreFailed = false;
    this.hasMore = false;
    this.errorMessage = '';
    this.authExpired = false;
    this.offset = 0;
    this.recentPlays = [];
    this.confirmedSongCount = 0;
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
    await this.loadFirst(this.searchQuery);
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

  private async loadFirst(query: string, refreshRandom: boolean = false): Promise<ViewRequestError | undefined> {
    const request: ViewRequest = this.requests.begin();
    const keepSongs: boolean = refreshRandom && !this.isSearchMode;
    if (!keepSongs) {
      this.updateSongs([]);
    }
    this.searchQuery = query;
    this.isSearchMode = query.length > 0;
    this.isLoading = true;
    this.isLoadingMore = false;
    this.loadMoreFailed = false;
    this.hasMore = false;
    this.errorMessage = '';
    this.authExpired = false;
    this.offset = 0;
    this.recentPlays = [];
    this.confirmedSongCount = 0;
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

      if (query.length > 0) {
        const response = await SubsonicApi.search3(query, {
          artistCount: 0, albumCount: 0, songCount: SEARCH_SONGS_SIZE, cancelToken: request.token
        });
        if (this.requests.isCurrent(request)) {
          this.updateSongs(response.searchResult3?.song ?? []);
        }
      } else if (this.kind === 'random') {
        const songs: Song[] = refreshRandom || this.randomSongs === null ?
          await SubsonicApi.getRandomSongs(RANDOM_SONGS_SIZE, request.token) : this.randomSongs;
        if (this.requests.isCurrent(request)) {
          this.randomSongs = songs;
          this.updateSongs(songs);
        }
      } else {
        if (this.kind === 'recent') {
          const entries: RecentPlayEntry[] = await RecentPlayHistoryStore.getInstance().snapshot();
          if (!this.requests.isCurrent(request)) {
            return undefined;
          }
          this.recentPlays = entries;
        }
        await this.loadPage(request, this.kind, 0);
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
      }
    }
    return failureResult;
  }

  async loadMore(retry: boolean = false): Promise<void> {
    if (this.isLoading || this.isLoadingMore || !this.hasMore || (this.loadMoreFailed && !retry)) {
      return;
    }
    const request: ViewRequest = this.requests.begin();
    this.isLoadingMore = true;
    this.loadMoreFailed = false;
    try {
      await this.loadPage(request, this.kind, this.offset);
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

  private async loadPage(request: ViewRequest, kind: MusicListKind, offset: number): Promise<void> {
    const page: MusicListPage = kind === 'recent' ?
      await MusicListSource.recentPage(this.recentPlays, offset, request) :
      await MusicListSource.albumPage(kind, offset, request);
    if (this.requests.isCurrent(request)) {
      const replacePartial: boolean = this.songs.length > this.confirmedSongCount;
      const previous: Song[] = replacePartial ? this.songs.slice(0, this.confirmedSongCount) : this.songs;
      const songs: Song[] = offset === 0 ? page.songs : MusicListSource.merge(previous, page.songs);
      this.updateSongs(songs, offset > 0 && !replacePartial);
      this.offset = page.nextOffset;
      this.hasMore = page.hasMore;
      this.loadMoreFailed = page.retryRequired === true;
      if (!this.loadMoreFailed) {
        this.confirmedSongCount = songs.length;
      }
    }
  }

  private updateSongs(songs: Song[], appendOnly: boolean = false): void {
    this.songs = songs;
    this.songRows.update(songs, appendOnly);
  }

  async removeFromRecent(songId: string): Promise<RecentPlayRemovalResult> {
    const auth: SavedAuth | null = AuthStore.getInstance().getCredentials();
    const result: RecentPlayRemovalResult = await RecentPlayHistoryStore.getInstance().removeSong(songId);
    if (auth !== AuthStore.getInstance().getCredentials()) {
      return 'skipped';
    }
    if (result === 'removed' && this.kind === 'recent' && !this.isSearchMode) {
      await this.loadFirst('');
    }
    return auth === AuthStore.getInstance().getCredentials() ? result : 'skipped';
  }
}
