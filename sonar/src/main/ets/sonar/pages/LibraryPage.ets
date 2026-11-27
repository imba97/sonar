import { LibraryViewModel } from '../viewmodel/LibraryViewModel';
import { Album, AlbumDetailRouteParam } from '../api/SubsonicTypes';
import { AuthPhase } from '../auth/AuthSession';
import { SuccessButton } from '../components/buttons/SuccessButton';
import { LoadingState } from '../components/feedback/LoadingState';
import { EmptyState } from '../components/feedback/EmptyState';
import { ErrorState } from '../components/feedback/ErrorState';
import { LibraryAlbumCard } from '../components/lists/LibraryAlbumCard';
import { ListPaginationFooter } from '../components/lists/ListPaginationFooter';
import { GlassSearchBar } from '../components/forms/GlassSearchBar';
import { SonarPageLayout } from '../components/layout/SonarPageLayout';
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
  @State private _playAllLoading: boolean = false;

  private updateGridColumnsByWidth(widthVp: number): void {
    const nextColumns: number = LibraryGridLayout.resolveColumns(widthVp);
    if (nextColumns !== this._gridColumns) {
      this._gridColumns = nextColumns;
    }
  }

  private requestToneAfter(load: Promise<void>): void {
    void load.finally((): void => BarToneSampler.request(1));
  }

  private submitSearch(): void {
    const keyword: string = this._searchKeyword.trim();
    if (keyword.length === 0) {
      if (this.vm.isSearchMode || this.vm.searchQuery.length > 0) {
        this.requestToneAfter(this.vm.loadNewest());
      }
      return;
    }
    if (this.vm.isSearchMode && keyword === this.vm.searchQuery) {
      return;
    }
    this.requestToneAfter(this.vm.searchAlbums(keyword));
  }

  private retryLoad(): void {
    if (this.vm.isSearchMode) {
      this.requestToneAfter(this.vm.searchAlbums(this.vm.searchQuery));
      return;
    }
    this.requestToneAfter(this.vm.loadNewest());
  }

  private showToast(message: string): void {
    ToastUtil.show(this, message, 1600);
  }

  private async playAllAlbum(album: Album): Promise<void> {
    if (this._playAllLoading) {
      return;
    }
    this._playAllLoading = true;
    try {
      await PlaybackService.playAlbumAll(album);
      PlaybackService.setPlaybackMode('listLoop');
    } catch (err) {
      const message: string = (err as Error).message;
      if (message === 'EMPTY_ALBUM') {
        this.showToast('暂无曲目');
      } else {
        this.showToast(message.length > 0 ? message : '加载专辑失败');
      }
    } finally {
      this._playAllLoading = false;
    }
  }

  private async appendAlbumToPlaylist(album: Album): Promise<void> {
    try {
      const added: number = await PlaybackService.appendAlbumToPlaylist(album.id);
      const title: string = album.title ?? album.name ?? '专辑';
      if (added > 0) {
        this.showToast(`已添加 ${added} 首到播放列表：${title}`);
      } else {
        this.showToast(`曲目已在播放列表中：${title}`);
      }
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
        onKeywordChange: (value: string) => {
          this._searchKeyword = value;
        },
        placeholder: '搜索专辑',
        sidePadding: 0,
        onSubmit: () => {
          this.submitSearch();
        }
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
    ListPaginationFooter({ failed: this.vm.loadMoreFailed,
      onRetry: (): void => this.requestToneAfter(this.vm.loadMore(true)) })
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
                SuccessButton({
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
              subtitle: this.vm.isSearchMode ? '试试更换关键词后再回车搜索' : '还没有专辑'
            })
          }
        } else {
          Repeat<Album>(this.vm.albums)
            .each((entry: RepeatItem<Album>) => {
              ListItem() {
                LibraryAlbumCard({
                  album: entry.item,
                  onPlayAll: (album: Album): void => {
                    void this.playAllAlbum(album);
                  },
                  onAppend: (album: Album): void => {
                    void this.appendAlbumToPlaylist(album);
                  }
                })
              }
              .margin({ bottom: LibraryGridLayout.mainAxisItemGap() })
              .onClick(() => {
                const routeParam: AlbumDetailRouteParam = { albumId: entry.item.id };
                this.appPathStack.pushPathByName('AlbumDetailPage', routeParam);
              })
            })
            .key((album: Album, index: number) => `${album.id}_${index}`)
            .virtualScroll()
        }
      }

      if (this.vm.isLoadingMore || this.vm.loadMoreFailed) {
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
    .cachedCount(2)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .onDidScroll(() => {
      BarToneSampler.request(1);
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
      this.activateLibrary();
    } else {
      this.vm.reset();
      this._searchKeyword = '';
    }
  }

  private activateLibrary(): void {
    this._searchKeyword = this.vm.searchQuery;
    if (this.vm.albums.length === 0) {
      if (this._searchKeyword.length > 0) {
        this.requestToneAfter(this.vm.searchAlbums(this._searchKeyword));
      } else {
        this.requestToneAfter(this.vm.loadNewest());
      }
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
