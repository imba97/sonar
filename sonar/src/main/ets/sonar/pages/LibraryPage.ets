import { LibraryViewModel } from '../viewmodel/LibraryViewModel';
import { Album, AlbumDetailRouteParam } from '../api/SubsonicTypes';
import { AuthPhase } from '../auth/AuthSession';
import { AuthStore, SavedAuth } from '../auth/AuthStore';
import { AppButton } from '../components/buttons/AppButton';
import { LoadingState } from '../components/feedback/LoadingState';
import { EmptyState } from '../components/feedback/EmptyState';
import { ErrorState } from '../components/feedback/ErrorState';
import { LibraryAlbumCard } from '../components/lists/LibraryAlbumCard';
import { ListPaginationFooter } from '../components/lists/ListPaginationFooter';
import { GlassSearchBar } from '../components/forms/GlassSearchBar';
import { SonarPageLayout } from '../components/layout/SonarPageLayout';
import { playlistAppendMessage } from '../components/playlist/PlaylistMessages';
import { ImmersivePageOffsets } from '../ui/layout/ImmersivePageOffsets';
import { BarToneSampler } from '../ui/color/BarToneSampler';
import { LibraryGridLayout } from '../ui/layout/LibraryGridLayout';
import { TabScrollerBridge } from '../ui/layout/TabScrollerBridge';
import {
  SonarPageRole,
  SonarScrollMode
} from '../ui/layout/SonarPageLayoutOptions';
import { UiTokens } from '../ui/tokens/UiTokens';
import { ToastUtil } from '../common/ToastUtil';
import { PlaybackService } from '../playback/PlaybackService';
import { PlaylistAppendResult } from '../playback/PlaylistResults';

@Component
export struct LibraryPage {
  @Consume('appPathStack') appPathStack: NavPathStack;
  @Consume('tabScrollerBridge') tabScrollerBridge: TabScrollerBridge = new TabScrollerBridge();
  @StorageProp('authPhase') @Watch('onAuthSnapshotChanged') authPhase: AuthPhase = 'booting';
  @StorageLink('rootTabActive') rootTabActive: boolean = false;
  @StorageProp('topRectHeight') topInset: number = 0;
  @StorageProp('bottomRectHeight') bottomInset: number = 0;
  @State vm: LibraryViewModel = new LibraryViewModel();
  @State private _searchKeyword: string = '';
  @State private _gridColumns: number = UiTokens.LIBRARY_GRID_MIN_COLUMNS;

  private updateGridColumnsByWidth(widthVp: number): void {
    const nextColumns: number = LibraryGridLayout.resolveColumns(widthVp);
    if (nextColumns !== this._gridColumns) {
      this._gridColumns = nextColumns;
    }
  }

  private requestToneAfter(load: Promise<void>): void {
    void load.finally((): void => BarToneSampler.request(1));
  }

  private updateSearchDraft(value: string): void {
    this._searchKeyword = value;
    if (value.length === 0 && this.vm.isSearchMode) {
      this.submitSearch('');
    }
  }

  private submitSearch(value: string): void {
    const keyword: string = value.trim();
    this._searchKeyword = keyword;
    if (keyword === this.vm.searchQuery && (this.vm.isLoading || this.vm.errorMessage.length === 0)) {
      return;
    }
    this.tabScrollerBridge.scrollerForTab(1).scrollToIndex(0, false);
    this.requestToneAfter(this.vm.searchAlbums(keyword));
  }

  private retryLoad(): void {
    this.requestToneAfter(this.vm.searchAlbums(this.vm.searchQuery));
  }

  private showToast(message: string): void {
    ToastUtil.show(this, message, 1600);
  }

  private openAlbumDetails(album: Album): void {
    const owner: SavedAuth | null = AuthStore.getInstance().getCredentials();
    if (this.authPhase !== 'authenticated' || owner === null || album.id.trim().length === 0) {
      return;
    }
    const route: AlbumDetailRouteParam = {
      album,
      ownerServer: owner.remoteServerUrl,
      ownerUsername: owner.username
    };
    this.appPathStack.pushPathByName('AlbumDetailPage', route);
  }

  private async playAllAlbum(album: Album): Promise<void> {
    try {
      await PlaybackService.playAlbumAll(album);
    } catch (err) {
      const message: string = (err as Error).message;
      if (message === 'EMPTY_ALBUM') {
        this.showToast('暂无曲目');
      } else {
        this.showToast(message.length > 0 ? message : '加载专辑失败');
      }
    }
  }

  private async appendAlbumToPlaylist(album: Album): Promise<void> {
    try {
      const result: PlaylistAppendResult = await PlaybackService.appendAlbumToPlaylist(album);
      const title: string = album.title ?? album.name ?? '专辑';
      this.showToast(playlistAppendMessage(result, title));
    } catch (err) {
      const message: string = (err as Error).message;
      this.showToast(message.length > 0 ? message : '添加失败');
    }
  }

  @Builder
  private buildLibrarySearchHeader() {
    Column() {
      GlassSearchBar({
        keyword: this._searchKeyword,
        placeholder: '搜索专辑',
        onKeywordChange: (value: string): void => this.updateSearchDraft(value),
        onSubmit: (value: string): void => this.submitSearch(value)
      })
    }
    .width('100%')
    .padding({
      top: ImmersivePageOffsets.contentTopPadding(SonarPageRole.TAB_ROOT, this.topInset)
    })
    .margin({ bottom: UiTokens.SECTION_GAP })
  }

  @Builder
  private buildPaginationFooter() {
    ListPaginationFooter({ action: this.vm.loadMoreAction,
      onAction: (): void => this.requestToneAfter(this.vm.loadMore(true)) })
  }

  @Builder
  private buildAlbumsList() {
    List({ scroller: this.tabScrollerBridge.scrollerForTab(1) }) {
      ListItemGroup({ header: this.buildLibrarySearchHeader }) {
        if (this.vm.isLoading && this.vm.albums.length === 0) {
          ListItem() {
            LoadingState({ message: this.vm.isSearchMode ? '正在搜索专辑…' : '正在获取专辑…' })
          }
        } else if (this.vm.errorMessage.length > 0 && this.vm.albums.length === 0) {
          ListItem() {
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
          }
        } else if (this.vm.albums.length === 0) {
          ListItem() {
            EmptyState({
              title: this.vm.isSearchMode ? '未找到结果' : '暂无数据',
              subtitle: this.vm.loadMoreAction === 'continue' ? '可以继续查找后续专辑' :
                (this.vm.isSearchMode ? '试试其他关键词' : '还没有专辑')
            })
          }
        } else {
          LazyForEach(this.vm.albumRows, (album: Album) => {
            ListItem() {
              LibraryAlbumCard({
                album: album,
                onPlayAll: (selected: Album): void => {
                  void this.playAllAlbum(selected);
                },
                onAppend: (selected: Album): void => {
                  void this.appendAlbumToPlaylist(selected);
                }
              })
            }
            .margin({ bottom: LibraryGridLayout.mainAxisItemGap() })
            .onClick(() => this.openAlbumDetails(album))
          }, (album: Album, index: number) => `${album.id}_${index}`)
        }
      }

      if (this.vm.isLoadingMore || this.vm.loadMoreAction !== 'none') {
        ListItemGroup({ footer: this.buildPaginationFooter })
      }
    }
    .width('100%')
    .height('100%')
    .padding({
      left: UiTokens.LIBRARY_PAGE_HORIZONTAL_PADDING,
      right: UiTokens.LIBRARY_PAGE_HORIZONTAL_PADDING
    })
    .backgroundColor(Color.Transparent)
    .contentEndOffset(ImmersivePageOffsets.tabContentEnd(this.bottomInset, this.rootTabActive))
    .lanes(this.vm.albums.length > 0 ? this._gridColumns : 1, LibraryGridLayout.lanesGap())
    .listDirection(Axis.Vertical)
    .sticky(this.vm.isSearchMode ? StickyStyle.Header : StickyStyle.None)
    .cachedCount(2)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .onDidScroll((offset: number) => {
      if (offset !== 0) {
        BarToneSampler.requestAfterScroll(1);
      }
    })
    .onAreaChange((_oldValue, newValue) => {
      const widthVp: number = LibraryGridLayout.contentWidthFromListArea(
        this.getUIContext(), newValue.width);
      this.updateGridColumnsByWidth(widthVp);
    })
    .onReachEnd(() => {
      this.requestToneAfter(this.vm.loadMore());
    })
  }

  aboutToAppear(): void {
    this.onAuthSnapshotChanged();
  }

  private onAuthSnapshotChanged(): void {
    if (this.authPhase === 'authenticated') {
      this.requestToneAfter(this.vm.ensureLoaded());
    } else {
      this.vm.reset();
      this._searchKeyword = '';
    }
  }

  @LocalBuilder
  buildUnauthenticatedBody() {
    Column() {
      if (this.authPhase === 'booting') {
        LoadingState({ message: '正在恢复会话…' })
      }
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  private buildUnauthenticatedScaffold() {
    SonarPageLayout({
      options: {
        role: SonarPageRole.TAB_ROOT,
        barToneTabIndex: 1,
        scrollMode: SonarScrollMode.SCROLL
      },
      content: this.buildUnauthenticatedBody
    })
  }

  @Builder
  private buildAuthenticatedScaffold() {
    Column() {
      this.buildAlbumsList()
    }
    .width('100%')
    .height('100%')
    .linearGradient({
      angle: 160,
      colors: [[UiTokens.COLOR_BG_GRADIENT_TOP, 0], [UiTokens.COLOR_BG_GRADIENT_BOTTOM, 1]]
    })
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .id('bar-tone-probe-1')
  }

  build() {
    if (this.authPhase === 'authenticated') {
      this.buildAuthenticatedScaffold()
    } else {
      this.buildUnauthenticatedScaffold()
    }
  }
}
