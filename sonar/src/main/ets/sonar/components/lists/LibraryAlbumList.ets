import { Album, AlbumDetailRouteParam } from '../../api/SubsonicTypes';
import { AuthPhase } from '../../auth/AuthSession';
import { AuthStore, SavedAuth } from '../../auth/AuthStore';
import { ToastUtil } from '../../common/ToastUtil';
import { PlaylistAppendResult } from '../../playback/PlaylistResults';
import { PlaybackService } from '../../playback/PlaybackService';
import { BarToneSampler } from '../../ui/color/BarToneSampler';
import { ImmersivePageOffsets } from '../../ui/layout/ImmersivePageOffsets';
import { LibraryGridLayout } from '../../ui/layout/LibraryGridLayout';
import { UiTokens } from '../../ui/tokens/UiTokens';
import { LibraryViewModel } from '../../viewmodel/LibraryViewModel';
import { playlistAppendMessage } from '../playlist/PlaylistMessages';
import { BrowseListStatus } from './BrowseListStatus';
import { LibraryAlbumCard } from './LibraryAlbumCard';
import { ListPaginationFooter } from './ListPaginationFooter';

@Component
export struct LibraryAlbumList {
  @Consume('appPathStack') private appPathStack: NavPathStack;
  @ObjectLink model: LibraryViewModel;
  @Prop searching: boolean = false;
  @StorageProp('authPhase') private authPhase: AuthPhase = 'booting';
  @StorageLink('rootTabActive') private rootTabActive: boolean = false;
  @StorageProp('bottomRectHeight') private bottomInset: number = 0;
  @State private gridColumns: number = UiTokens.LIBRARY_GRID_MIN_COLUMNS;
  scroller: Scroller = new Scroller();

  private requestToneAfter(load: Promise<void>): void {
    void load.finally((): void => BarToneSampler.request(1));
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
      return this.model.searchQuery.length > 0 ? '未找到专辑' : '输入关键词搜索专辑';
    }
    return '暂无专辑';
  }

  private emptySubtitle(): string {
    if (this.model.loadMoreAction === 'continue') {
      return '可以继续查找后续专辑';
    }
    return this.searching && this.model.searchQuery.length > 0 ? '试试其他关键词' : '';
  }

  @Builder
  private buildPaginationFooter() {
    ListPaginationFooter({
      action: this.model.loadMoreAction,
      onAction: (): void => this.requestToneAfter(this.model.loadMore(true))
    })
  }

  build() {
    List({ scroller: this.scroller }) {
      ListItemGroup() {
        if (this.model.albums.length === 0) {
          ListItem() {
            BrowseListStatus({
              loading: this.model.isLoading,
              loadingMessage: this.searching ? '正在搜索专辑…' : '正在获取专辑…',
              errorMessage: this.model.errorMessage,
              authExpired: this.model.authExpired,
              emptyTitle: this.emptyTitle(),
              emptySubtitle: this.emptySubtitle(),
              emptyTopPadding: this.searching ? 40 : 0,
              onRetry: (): void => this.requestToneAfter(this.model.searchAlbums(this.model.searchQuery))
            })
          }
        } else {
          LazyForEach(this.model.albumRows, (album: Album) => {
            ListItem() {
              LibraryAlbumCard({
                album: album,
                onPlayAll: (selected: Album): void => { void this.playAllAlbum(selected); },
                onAppend: (selected: Album): void => { void this.appendAlbumToPlaylist(selected); }
              })
            }
            .margin({ bottom: LibraryGridLayout.mainAxisItemGap() })
            .onClick((): void => this.openAlbumDetails(album))
          }, (album: Album, index: number) => `${album.id}_${index}`)
        }
      }

      if (this.model.isLoadingMore || this.model.loadMoreAction !== 'none') {
        ListItemGroup({ footer: this.buildPaginationFooter })
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: UiTokens.LIBRARY_PAGE_HORIZONTAL_PADDING, right: UiTokens.LIBRARY_PAGE_HORIZONTAL_PADDING })
    .backgroundColor(Color.Transparent)
    .contentEndOffset(ImmersivePageOffsets.tabContentEnd(this.bottomInset, this.rootTabActive))
    .lanes(this.model.albums.length > 0 ? this.gridColumns : 1, LibraryGridLayout.lanesGap())
    .listDirection(Axis.Vertical)
    .cachedCount(2)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .onDidScroll((offset: number): void => {
      if (offset !== 0) {
        BarToneSampler.requestAfterScroll(1);
      }
    })
    .onAreaChange((_oldValue, newValue): void => {
      const width: number = LibraryGridLayout.contentWidthFromListArea(this.getUIContext(), newValue.width);
      const columns: number = LibraryGridLayout.resolveColumns(width);
      if (columns !== this.gridColumns) {
        this.gridColumns = columns;
      }
    })
    .onReachEnd((): void => this.requestToneAfter(this.model.loadMore()))
  }
}
