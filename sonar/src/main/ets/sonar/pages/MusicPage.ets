import { MusicListKind, Song } from '../api/SubsonicTypes';
import { AuthPhase } from '../auth/AuthSession';
import { ToastUtil } from '../common/ToastUtil';
import { AppButton } from '../components/buttons/AppButton';
import { EmptyState } from '../components/feedback/EmptyState';
import { LoadingState } from '../components/feedback/LoadingState';
import {
  MUSIC_KIND_INDEX_RANDOM,
  MusicKindSegment,
  musicKindFromIndex,
  musicKindToIndex
} from '../components/forms/MusicKindSegment';
import { BrowseSearchLayout } from '../components/layout/BrowseSearchLayout';
import { MusicSearchResults, MusicSearchScope } from '../components/lists/MusicSearchResults';
import { MusicTabList } from '../components/lists/MusicTabList';
import { BarToneSampler } from '../ui/color/BarToneSampler';
import { TabScrollerBridge } from '../ui/layout/TabScrollerBridge';
import { UiTokens } from '../ui/tokens/UiTokens';
import { LibraryViewModel } from '../viewmodel/LibraryViewModel';
import { MusicViewModel } from '../viewmodel/MusicViewModel';

@Component
export struct MusicPage {
  @Consume('tabScrollerBridge') private tabScrollerBridge: TabScrollerBridge = new TabScrollerBridge();
  @StorageProp('authPhase') @Watch('onAuthSnapshotChanged') private authPhase: AuthPhase = 'booting';
  @State private model: MusicViewModel = MusicViewModel.getInstance();
  @State private albums: LibraryViewModel = LibraryViewModel.getInstance();
  @State private searchKeyword: string = '';
  @State private searchScope: MusicSearchScope = 'songs';
  @State private refreshSpinDeg: number = 0;
  @State private randomRefreshing: boolean = false;

  aboutToAppear(): void {
    this.onAuthSnapshotChanged();
  }

  private onAuthSnapshotChanged(): void {
    if (this.authPhase === 'authenticated') {
      void this.model.activate();
    } else {
      this.model.reset();
      this.albums.reset();
      this.closeSearch();
    }
  }

  private updateSearchKeyword(keyword: string): void {
    if (keyword === this.searchKeyword) {
      return;
    }
    this.searchKeyword = keyword;
    this.tabScrollerBridge.searchScrollerForTab(0).scrollToIndex(0, false);
  }

  private selectSearchScope(scope: MusicSearchScope): void {
    if (scope === this.searchScope) {
      return;
    }
    this.tabScrollerBridge.searchScrollerForTab(0).scrollToIndex(0, false);
    this.searchScope = scope;
    if (scope === 'albums') {
      void this.albums.ensureLoaded().finally((): void => BarToneSampler.request(0));
    }
  }

  private closeSearch(): void {
    this.searchKeyword = '';
    this.searchScope = 'songs';
  }

  private async removeFromRecent(song: Song): Promise<void> {
    const result = await this.model.removeFromRecent(song.id);
    if (result === 'removed') {
      ToastUtil.show(this, `已从最近播放移除：${song.title}`);
    } else if (result === 'failed') {
      ToastUtil.show(this, '移除失败，请重试');
    }
  }

  private triggerRefreshSpin(): void {
    this.getUIContext()?.animateTo(
      { duration: 400, curve: Curve.EaseOut },
      () => { this.refreshSpinDeg += 360; }
    );
  }

  private async handleKindSelect(index: number): Promise<void> {
    const nextKind: MusicListKind = musicKindFromIndex(index);
    if (index === MUSIC_KIND_INDEX_RANDOM && musicKindToIndex(this.model.kind) === MUSIC_KIND_INDEX_RANDOM) {
      if (this.randomRefreshing || this.model.isLoading) {
        return;
      }
      this.randomRefreshing = true;
      try {
        this.triggerRefreshSpin();
        const failure = await this.model.reloadRandom();
        if (failure !== undefined && !failure.expired && this.model.songs.length > 0) {
          ToastUtil.show(this, '刷新失败，已保留当前歌曲');
        }
      } finally {
        this.randomRefreshing = false;
      }
      return;
    }
    if (nextKind !== this.model.kind) {
      this.tabScrollerBridge.scrollerForTab(0).scrollToIndex(0, false);
    }
    await this.model.setKind(nextKind);
  }

  @LocalBuilder
  buildKinds() {
    Column() {
      MusicKindSegment({
        selectedIndex: musicKindToIndex(this.model.kind),
        refreshSpinDeg: this.refreshSpinDeg,
        onSelect: (index: number): void => { void this.handleKindSelect(index); }
      })
    }
    .width('100%')
    .margin({ bottom: UiTokens.SECTION_GAP })
  }

  @LocalBuilder
  buildBrowseContent() {
    MusicTabList({
      model: this.model,
      scroller: this.tabScrollerBridge.scrollerForTab(0),
      header: this.buildKinds,
      onRemoveFromRecent: (song: Song): void => { void this.removeFromRecent(song); }
    })
  }

  @LocalBuilder
  buildSearchContent() {
    MusicSearchResults({
      music: this.model,
      library: this.albums,
      scope: this.$searchScope,
      keyword: this.$searchKeyword,
      scroller: this.tabScrollerBridge.searchScrollerForTab(0)
    })
  }

  @LocalBuilder
  buildSearchScopes() {
    MusicSearchScopePicker({
      selectedScope: this.$searchScope,
      onSelect: (scope: MusicSearchScope): void => this.selectSearchScope(scope)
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
      BrowseSearchLayout({
        title: '音乐',
        placeholder: this.searchScope === 'songs' ? '筛选当前歌曲列表' : '筛选专辑列表',
        rootTab: 0,
        browseContent: this.buildBrowseContent,
        searchContent: this.buildSearchContent,
        searchControls: this.buildSearchScopes,
        onKeywordChange: (keyword: string): void => this.updateSearchKeyword(keyword),
        onCloseSearch: (): void => this.closeSearch()
      })
    } else if (this.authPhase === 'booting') {
      this.buildBootingBody()
    } else {
      this.buildAnonymousBody()
    }
  }
}

@Component
struct MusicSearchScopePicker {
  @Link selectedScope: MusicSearchScope;
  onSelect: (scope: MusicSearchScope) => void = (_scope: MusicSearchScope) => {};

  @Builder
  private scopeButton(scope: MusicSearchScope, label: string) {
    AppButton({
      text: label,
      buttonSize: 'tool',
      variant: this.selectedScope === scope ? 'secondary' : 'text',
      controlId: `browse-search-scope-${scope}`,
      accessibilityLabel: this.selectedScope === scope ? `${label}，已选择` : label,
      onPressed: (): void => this.onSelect(scope)
    })
  }

  build() {
    Row({ space: 8 }) {
      this.scopeButton('songs', '当前歌曲列表')
      this.scopeButton('albums', '专辑列表')
    }
    .width('100%')
  }
}
