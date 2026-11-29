import { Song } from '../../api/SubsonicTypes';
import { ImmersivePageOffsets } from '../../ui/layout/ImmersivePageOffsets';
import { MusicViewModel } from '../../viewmodel/MusicViewModel';
import { BrowseListStatus } from './BrowseListStatus';
import { MusicListView } from './MusicListView';

@Builder
function emptyMusicHeader() {
}

@Component
export struct MusicTabList {
  @ObjectLink model: MusicViewModel;
  @Prop searching: boolean = false;
  @StorageLink('rootTabActive') private rootTabActive: boolean = false;
  @StorageProp('bottomRectHeight') private bottomInset: number = 0;
  @BuilderParam header: () => void = emptyMusicHeader;
  scroller: Scroller = new Scroller();
  onRemoveFromRecent: (song: Song) => void = (_song: Song) => {};

  private emptyTitle(): string {
    if (this.searching && this.model.searchQuery.length === 0) {
      return '输入关键词搜索歌曲';
    }
    return this.searching || this.model.loadMoreAction === 'continue' ? '未找到歌曲' : '暂无歌曲';
  }

  private emptySubtitle(): string {
    if (this.model.loadMoreAction === 'continue') {
      return '可以继续加载更多结果';
    }
    if (this.searching) {
      return this.model.searchQuery.length > 0 ? '试试其他关键词' : '';
    }
    return '还没有可展示的曲目';
  }

  @LocalBuilder
  buildHeader() {
    this.header()
  }

  @LocalBuilder
  buildStatus() {
    BrowseListStatus({
      loading: this.model.isLoading,
      loadingMessage: this.searching ? '正在搜索歌曲…' : '正在加载歌曲…',
      errorMessage: this.model.errorMessage,
      authExpired: this.model.authExpired,
      emptyTitle: this.emptyTitle(),
      emptySubtitle: this.emptySubtitle(),
      emptyTopPadding: this.searching ? 40 : 56,
      onRetry: (): void => { void this.model.loadCurrentKind(); }
    })
  }

  build() {
    MusicListView({
      songs: this.model.songs,
      stableRows: !this.searching && (this.model.kind === 'frequent' || this.model.kind === 'newest'),
      dataSource: this.model.songRows,
      variant: 'browse',
      toneTabIndex: 0,
      scroller: this.scroller,
      header: this.buildHeader,
      emptyContent: this.buildStatus,
      showRemoveFromRecent: !this.searching && this.model.kind === 'recent',
      isLoadingMore: this.model.isLoadingMore,
      loadMoreAction: this.model.loadMoreAction,
      bottomOffset: ImmersivePageOffsets.tabContentEnd(this.bottomInset, this.rootTabActive),
      onReachEnd: (): void => { void this.model.loadMore(); },
      onLoadMoreAction: (): void => { void this.model.loadMore(true); },
      onRemoveFromRecent: this.onRemoveFromRecent
    })
  }
}
