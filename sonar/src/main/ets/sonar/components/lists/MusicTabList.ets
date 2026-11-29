import { Song } from '../../api/SubsonicTypes';
import { ImmersivePageOffsets } from '../../ui/layout/ImmersivePageOffsets';
import { filteredListLoadAction, LoadedListFilter } from '../../ui/layout/LoadedListFilter';
import { MusicViewModel } from '../../viewmodel/MusicViewModel';
import { LoadMoreAction } from '../../viewmodel/ResultPager';
import { BrowseListStatus } from './BrowseListStatus';
import { MusicListView } from './MusicListView';

@Builder
function emptyMusicHeader() {
}

@Component
export struct MusicTabList {
  @ObjectLink @Watch('refreshMatches') model: MusicViewModel;
  @Prop searching: boolean = false;
  @Prop @Watch('refreshMatches') filterKeyword: string = '';
  @StorageLink('rootTabActive') private rootTabActive: boolean = false;
  @StorageProp('bottomRectHeight') private bottomInset: number = 0;
  @BuilderParam header: () => void = emptyMusicHeader;
  @State private matches: Song[] = [];
  scroller: Scroller = new Scroller();
  onRemoveFromRecent: (song: Song) => void = (_song: Song) => {};
  private readonly filter: LoadedListFilter<Song> = new LoadedListFilter<Song>();

  aboutToAppear(): void {
    this.refreshMatches();
  }

  private refreshMatches(): void {
    if (this.searching) {
      this.matches = this.filter.update(this.model.songs, this.filterKeyword, (song: Song): string =>
        `${song.title} ${song.artist || ''} ${song.album || ''}`);
    }
  }

  private showListState(): boolean {
    return !this.searching || this.filterKeyword.length > 0;
  }

  private loadMoreAction(): LoadMoreAction {
    if (!this.searching) {
      return this.model.loadMoreAction;
    }
    return filteredListLoadAction(this.filterKeyword, this.model.hasMore,
      this.model.isLoading || this.model.isLoadingMore, this.model.loadMoreAction);
  }

  private emptyTitle(): string {
    if (this.searching) {
      return this.filterKeyword.length === 0 ? '输入关键词筛选当前歌曲列表' : '当前列表未找到歌曲';
    }
    return this.model.loadMoreAction === 'continue' ? '未找到歌曲' : '暂无歌曲';
  }

  private emptySubtitle(): string {
    if (this.searching) {
      return this.loadMoreAction() === 'continue' ? '可以继续加载列表中的歌曲' :
        (this.filterKeyword.length > 0 ? '试试其他关键词' : '');
    }
    return this.model.loadMoreAction === 'continue' ? '可以继续加载更多结果' : '还没有可展示的曲目';
  }

  @LocalBuilder
  buildHeader() {
    this.header()
  }

  @LocalBuilder
  buildStatus() {
    BrowseListStatus({
      loading: this.showListState() && this.model.isLoading,
      loadingMessage: '正在加载歌曲…',
      errorMessage: this.showListState() ? this.model.errorMessage : '',
      authExpired: this.model.authExpired,
      emptyTitle: this.emptyTitle(),
      emptySubtitle: this.emptySubtitle(),
      emptyTopPadding: this.searching ? 40 : 56,
      onRetry: (): void => { void this.model.loadCurrentKind(); }
    })
  }

  build() {
    MusicListView({
      songs: this.searching ? this.matches : this.model.songs,
      stableRows: !this.searching && (this.model.kind === 'frequent' || this.model.kind === 'newest'),
      dataSource: this.searching ? this.filter.rows : this.model.songRows,
      variant: 'browse',
      toneTabIndex: 0,
      scroller: this.scroller,
      header: this.buildHeader,
      emptyContent: this.buildStatus,
      showRemoveFromRecent: !this.searching && this.model.kind === 'recent',
      isLoadingMore: this.showListState() && this.model.isLoadingMore,
      loadMoreAction: this.loadMoreAction(),
      bottomOffset: ImmersivePageOffsets.tabContentEnd(this.bottomInset, this.rootTabActive),
      onReachEnd: (): void => { if (!this.searching) { void this.model.loadMore(); } },
      onLoadMoreAction: (): void => { void this.model.loadMore(true); },
      onRemoveFromRecent: this.onRemoveFromRecent
    })
  }
}
