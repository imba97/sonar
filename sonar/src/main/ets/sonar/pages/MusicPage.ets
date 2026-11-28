import { MusicListKind, Song } from '../api/SubsonicTypes';
import { AuthPhase } from '../auth/AuthSession';
import { AppButton } from '../components/buttons/AppButton';
import { GlassSearchBar } from '../components/forms/GlassSearchBar';
import {
  MUSIC_KIND_INDEX_RANDOM,
  MusicKindSegment,
  musicKindFromIndex,
  musicKindToIndex
} from '../components/forms/MusicKindSegment';
import { LoadingState } from '../components/feedback/LoadingState';
import { EmptyState } from '../components/feedback/EmptyState';
import { ErrorState } from '../components/feedback/ErrorState';
import { MusicListView } from '../components/lists/MusicListView';
import { ToastUtil } from '../common/ToastUtil';
import { ImmersivePageOffsets } from '../ui/layout/ImmersivePageOffsets';
import { TabScrollerBridge } from '../ui/layout/TabScrollerBridge';
import { SonarPageRole } from '../ui/layout/SonarPageLayoutOptions';
import { UiTokens } from '../ui/tokens/UiTokens';
import { MusicViewModel } from '../viewmodel/MusicViewModel';

@Component
export struct MusicPage {
  @Consume('appPathStack') appPathStack: NavPathStack;
  @Consume('tabScrollerBridge') tabScrollerBridge: TabScrollerBridge = new TabScrollerBridge();
  @StorageProp('authPhase') @Watch('onAuthSnapshotChanged') authPhase: AuthPhase = 'booting';
  @StorageLink('rootTabActive') rootTabActive: boolean = false;
  @StorageProp('topRectHeight') topInset: number = 0;
  @StorageProp('bottomRectHeight') bottomInset: number = 0;
  @State vm: MusicViewModel = MusicViewModel.getInstance();
  @State private searchDraft: string = '';
  @State private refreshSpinDeg: number = 0;
  @State private randomRefreshing: boolean = false;

  aboutToAppear(): void {
    this.searchDraft = this.vm.searchQuery;
    this.onAuthSnapshotChanged();
  }

  private onAuthSnapshotChanged(): void {
    if (this.authPhase === 'authenticated') {
      void this.vm.activate();
    } else {
      this.vm.reset();
      this.searchDraft = '';
    }
  }

  private updateSearchDraft(value: string): void {
    this.searchDraft = value;
    if (value.length === 0 && this.vm.isSearchMode) {
      this.submitSearch('');
    }
  }

  private submitSearch(value: string): void {
    const query: string = value.trim();
    this.searchDraft = query;
    if (query === this.vm.searchQuery && (this.vm.isLoading || this.vm.errorMessage.length === 0)) {
      return;
    }
    this.scrollToListStart();
    void this.vm.searchSongs(query);
  }

  private scrollToListStart(): void {
    this.tabScrollerBridge.scrollerForTab(0).scrollToIndex(0, false);
  }

  private retryLoad(): void {
    void this.vm.loadCurrentKind();
  }

  private async removeFromRecent(song: Song): Promise<void> {
    const result = await this.vm.removeFromRecent(song.id);
    if (result === 'removed') {
      ToastUtil.show(this, `已从最近播放移除：${song.title}`);
    } else if (result === 'failed') {
      ToastUtil.show(this, '移除失败，请重试');
    }
  }

  private triggerRefreshSpin(): void {
    this.getUIContext()?.animateTo(
      { duration: 400, curve: Curve.EaseOut },
      () => {
        this.refreshSpinDeg = this.refreshSpinDeg + 360;
      }
    );
  }

  private async handleKindSelect(index: number): Promise<void> {
    const nextKind: MusicListKind = musicKindFromIndex(index);
    this.searchDraft = '';
    if (!this.vm.isSearchMode && index === MUSIC_KIND_INDEX_RANDOM &&
      musicKindToIndex(this.vm.kind) === MUSIC_KIND_INDEX_RANDOM) {
      if (this.randomRefreshing || this.vm.isLoading) {
        return;
      }
      this.randomRefreshing = true;
      try {
        this.triggerRefreshSpin();
        const failure = await this.vm.reloadRandom();
        if (failure !== undefined && !failure.expired && this.vm.songs.length > 0) {
          ToastUtil.show(this, '刷新失败，已保留当前歌曲');
        }
      } finally {
        this.randomRefreshing = false;
      }
      return;
    }
    if (this.vm.isSearchMode || nextKind !== this.vm.kind) {
      this.scrollToListStart();
    }
    await this.vm.setKind(nextKind);
  }

  @LocalBuilder
  buildMusicListHeader() {
    Column({ space: UiTokens.SECTION_GAP }) {
      GlassSearchBar({
        keyword: this.searchDraft,
        placeholder: '搜索歌曲',
        onKeywordChange: (value: string): void => this.updateSearchDraft(value),
        onSubmit: (value: string): void => this.submitSearch(value)
      })
      MusicKindSegment({
        selectedIndex: this.vm.isSearchMode ? -1 : musicKindToIndex(this.vm.kind),
        refreshSpinDeg: this.refreshSpinDeg,
        onSelect: (index: number) => {
          void this.handleKindSelect(index);
        }
      })
    }
    .width('100%')
    .padding({
      top: ImmersivePageOffsets.contentTopPadding(SonarPageRole.TAB_ROOT, this.topInset)
    })
    .margin({ bottom: UiTokens.SECTION_GAP })
  }

  @LocalBuilder
  buildListStatus() {
    if (this.vm.isLoading) {
      LoadingState({ message: this.vm.isSearchMode ? '正在搜索歌曲…' : '正在加载歌曲…' })
    } else if (this.vm.errorMessage.length > 0) {
      Column() {
        ErrorState({
          message: this.vm.errorMessage,
          onRetryPress: () => {
            this.retryLoad();
          }
        })
        if (this.vm.authExpired) {
          AppButton({
            variant: 'success',
            compact: true,
            text: '重新登录',
            onPressed: () => {
              this.appPathStack.replacePathByName('LoginPage', null);
            }
          })
          .margin({ top: 10 })
        }
      }
      .width('100%')
      .padding({ left: 6, right: 6 })
    } else {
      EmptyState({
        icon: '',
        title: this.vm.isSearchMode || this.vm.loadMoreAction === 'continue' ? '未找到歌曲' : '暂无歌曲',
        subtitle: this.vm.loadMoreAction === 'continue' ? '可以继续加载更多结果' :
          (this.vm.isSearchMode ? '试试其他关键词' : '还没有可展示的曲目'),
        contentPaddingTop: 56
      })
    }
  }

  @Builder
  private buildSongsList() {
    MusicListView({
      songs: this.vm.songs,
      stableRows: !this.vm.isSearchMode && (this.vm.kind === 'frequent' || this.vm.kind === 'newest'),
      dataSource: this.vm.songRows,
      variant: 'browse',
      toneTabIndex: 0,
      scroller: this.tabScrollerBridge.scrollerForTab(0),
      header: this.buildMusicListHeader,
      emptyContent: this.buildListStatus,
      showRemoveFromRecent: !this.vm.isSearchMode && this.vm.kind === 'recent',
      isLoadingMore: this.vm.isLoadingMore,
      loadMoreAction: this.vm.loadMoreAction,
      bottomOffset: ImmersivePageOffsets.tabContentEnd(this.bottomInset, this.rootTabActive),
      onReachEnd: () => {
        void this.vm.loadMore();
      },
      onLoadMoreAction: (): void => { void this.vm.loadMore(true); },
      onRemoveFromRecent: (song: Song) => {
        void this.removeFromRecent(song);
      }
    })
  }

  @Builder
  private buildBootingBody() {
    Column() {
      LoadingState({ message: '正在恢复会话…' })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  private buildAnonymousBody() {
    Column() {
      EmptyState({
        title: '未登录',
        subtitle: '请在我的 > 服务器完成登录'
      })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .padding({ left: UiTokens.PAGE_HORIZONTAL_PADDING, right: UiTokens.PAGE_HORIZONTAL_PADDING })
  }

  build() {
    if (this.authPhase === 'authenticated') {
      Column() {
        this.buildSongsList()
      }
      .width('100%')
      .height('100%')
      .linearGradient({
        angle: 160,
        colors: [[UiTokens.COLOR_BG_GRADIENT_TOP, 0], [UiTokens.COLOR_BG_GRADIENT_BOTTOM, 1]]
      })
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      .id('bar-tone-probe-0')
    } else if (this.authPhase === 'booting') {
      this.buildBootingBody()
    } else {
      this.buildAnonymousBody()
    }
  }
}
