import { Album, AlbumDetailRouteParam } from '../../api/SubsonicTypes';
import { AuthPhase } from '../../auth/AuthSession';
import { AuthStore, SavedAuth } from '../../auth/AuthStore';
import { ToastUtil } from '../../common/ToastUtil';
import { PlaylistAppendResult } from '../../playback/PlaylistResults';
import { PlaybackService } from '../../playback/PlaybackService';
import { BarToneSampler } from '../../ui/color/BarToneSampler';
import { ImmersivePageOffsets } from '../../ui/layout/ImmersivePageOffsets';
import { LibraryGridLayout } from '../../ui/layout/LibraryGridLayout';
import { filteredListLoadAction, LoadedListFilter } from '../../ui/layout/LoadedListFilter';
import { UiTokens } from '../../ui/tokens/UiTokens';
import { LibraryViewModel } from '../../viewmodel/LibraryViewModel';
import { LoadMoreAction } from '../../viewmodel/ResultPager';
import { playlistAppendMessage } from '../playlist/PlaylistMessages';
import { BrowseListStatus } from './BrowseListStatus';
import { LibraryAlbumCard } from './LibraryAlbumCard';
import { ListPaginationFooter } from './ListPaginationFooter';

@Component
export struct LibraryAlbumList {
  @Consume('appPathStack') private appPathStack: NavPathStack;
  @ObjectLink @Watch('refreshMatches') model: LibraryViewModel;
  @Prop searching: boolean = false;
  @Prop @Watch('refreshMatches') filterKeyword: string = '';
  @Prop toneTabIndex: number = 1;
  @StorageProp('authPhase') private authPhase: AuthPhase = 'booting';
  @StorageLink('rootTabActive') private rootTabActive: boolean = false;
  @StorageProp('bottomRectHeight') private bottomInset: number = 0;
  @State private gridColumns: number = UiTokens.LIBRARY_GRID_MIN_COLUMNS;
  @State private matches: Album[] = [];
  scroller: Scroller = new Scroller();
  private readonly filter: LoadedListFilter<Album> = new LoadedListFilter<Album>();

  aboutToAppear(): void {
    this.refreshMatches();
  }

  private refreshMatches(): void {
    if (this.searching) {
      this.matches = this.filter.update(this.model.albums, this.filterKeyword, (album: Album): string =>
        `${album.title ?? album.name ?? ''} ${album.artist || ''}`);
    }
  }

  private shownAlbums(): Album[] {
    return this.searching ? this.matches : this.model.albums;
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

  private requestToneAfter(load: Promise<void>): void {
    void load.finally((): void => BarToneSampler.request(this.toneTabIndex));
  }

  private openAlbumDetails(album: Album): void {
    const owner: SavedAuth | null = AuthStore.getInstance().getCredentials();
    if (this.authPhase !== 'authenticated' || owner === null || album.id.trim().length === 0) {
      return;
    }
    const route: AlbumDetailRouteParam = {
      album,
      ownerServer: owner.serverIdentity,
      ownerUsername: owner.username
    };
    this.appPathStack.pushPathByName('AlbumDetailPage', route);
  }

  private async playAllAlbum(album: Album): Promise<void> {
    try {
      await PlaybackService.playAlbumAll(album);
    } catch (err) {
      const message: string = (err as Error).message;
      ToastUtil.show(this, message === 'EMPTY_ALBUM' ? '暂无曲目' : (message || '加载专辑失败'), 1600);
    }
  }

  private async appendAlbumToPlaylist(album: Album): Promise<void> {
    try {
      const result: PlaylistAppendResult = await PlaybackService.appendAlbumToPlaylist(album);
      const title: string = album.title ?? album.name ?? '专辑';
      ToastUtil.show(this, playlistAppendMessage(result, title), 1600);
    } catch (err) {
      ToastUtil.show(this, (err as Error).message || '添加失败', 1600);
    }
  }

  private emptyTitle(): string {
    if (this.searching) {
      return this.filterKeyword.length > 0 ? '当前列表未找到专辑' : '输入关键词筛选专辑列表';
    }
    return '暂无专辑';
  }

  private emptySubtitle(): string {
    if (this.loadMoreAction() === 'continue') {
      return '可以继续查找后续专辑';
    }
    return this.searching && this.filterKeyword.length > 0 ? '试试其他关键词' : '';
  }

  @Builder
  private buildPaginationFooter() {
    ListPaginationFooter({
      action: this.loadMoreAction(),
      onAction: (): void => this.requestToneAfter(this.model.loadMore(true))
    })
  }

  build() {
    List({ scroller: this.scroller }) {
      ListItemGroup() {
        if (this.shownAlbums().length === 0) {
          ListItem() {
            BrowseListStatus({
              loading: this.showListState() && this.model.isLoading,
              loadingMessage: '正在获取专辑…',
              errorMessage: this.showListState() ? this.model.errorMessage : '',
              authExpired: this.model.authExpired,
              emptyTitle: this.emptyTitle(),
              emptySubtitle: this.emptySubtitle(),
              emptyTopPadding: this.searching ? 40 : 0,
              onRetry: (): void => this.requestToneAfter(this.model.reload())
            })
          }
        } else {
          LazyForEach(this.searching ? this.filter.rows : this.model.albumRows, (album: Album) => {
            ListItem() {
              LibraryAlbumCard({
                album: album,
                toneTabIndex: this.toneTabIndex,
                onPlayAll: (selected: Album): void => { void this.playAllAlbum(selected); },
                onAppend: (selected: Album): void => { void this.appendAlbumToPlaylist(selected); }
              })
            }
            .margin({ bottom: LibraryGridLayout.mainAxisItemGap() })
            .onClick((): void => this.openAlbumDetails(album))
          }, (album: Album, index: number) => `${album.id}_${index}`)
        }
      }

      if ((this.showListState() && this.model.isLoadingMore) || this.loadMoreAction() !== 'none') {
        ListItemGroup({ footer: this.buildPaginationFooter })
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: UiTokens.LIBRARY_PAGE_HORIZONTAL_PADDING, right: UiTokens.LIBRARY_PAGE_HORIZONTAL_PADDING })
    .backgroundColor(Color.Transparent)
    .contentEndOffset(ImmersivePageOffsets.tabContentEnd(this.bottomInset, this.rootTabActive))
    .lanes(this.shownAlbums().length > 0 ? this.gridColumns : 1, LibraryGridLayout.lanesGap())
    .listDirection(Axis.Vertical)
    .cachedCount(2)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .onDidScroll((offset: number): void => {
      if (offset !== 0) {
        BarToneSampler.requestAfterScroll(this.toneTabIndex);
      }
    })
    .onAreaChange((_oldValue, newValue): void => {
      const width: number = LibraryGridLayout.contentWidthFromListArea(this.getUIContext(), newValue.width);
      const columns: number = LibraryGridLayout.resolveColumns(width);
      if (columns !== this.gridColumns) {
        this.gridColumns = columns;
      }
    })
    .onReachEnd((): void => { if (!this.searching) { this.requestToneAfter(this.model.loadMore()); } })
  }
}
