import { Album, AlbumDetailRouteParam } from '../api/SubsonicTypes';
import { AuthStore, SavedAuth } from '../auth/AuthStore';
import { ToastUtil } from '../common/ToastUtil';
import { EmptyState } from '../components/feedback/EmptyState';
import { ErrorState } from '../components/feedback/ErrorState';
import { LoadingState } from '../components/feedback/LoadingState';
import { BrowseSearchScope } from '../components/forms/GlassSearchBar';
import { LibraryAlbumCard } from '../components/lists/LibraryAlbumCard';
import { ListPaginationFooter } from '../components/lists/ListPaginationFooter';
import { MusicListView } from '../components/lists/MusicListView';
import { SecondaryHdsDestination } from '../components/navigation/SecondaryHdsDestination';
import { playlistAppendMessage } from '../components/playlist/PlaylistMessages';
import { PlaylistAppendResult } from '../playback/PlaylistResults';
import { PlaybackService } from '../playback/PlaybackService';
import { ImmersivePageOffsets } from '../ui/layout/ImmersivePageOffsets';
import { LibraryGridLayout } from '../ui/layout/LibraryGridLayout';
import { GlassSurfaceHelper } from '../ui/material/GlassSurfaceHelper';
import { UiTokens } from '../ui/tokens/UiTokens';
import { LibraryViewModel } from '../viewmodel/LibraryViewModel';
import { MusicViewModel } from '../viewmodel/MusicViewModel';

@Builder
function emptyAlbumSearchContent() {
}

@Component
struct AlbumSearchResults {
  @Consume('appPathStack') private appPathStack: NavPathStack;
  @ObjectLink model: LibraryViewModel;
  @Prop bottomOffset: number = 0;
  @BuilderParam emptyContent: () => void = emptyAlbumSearchContent;
  @State private columns: number = UiTokens.LIBRARY_GRID_MIN_COLUMNS;
  scroller: Scroller = new Scroller();

  private openAlbum(album: Album): void {
    const owner: SavedAuth | null = AuthStore.getInstance().getCredentials();
    if (owner === null || album.id.trim().length === 0) {
      return;
    }
    const route: AlbumDetailRouteParam = {
      album,
      ownerServer: owner.serverIdentity,
      ownerUsername: owner.username
    };
    this.appPathStack.pushPathByName('AlbumDetailPage', route);
  }

  private async playAlbum(album: Album): Promise<void> {
    try {
      await PlaybackService.playAlbumAll(album);
    } catch (err) {
      const message: string = (err as Error).message;
      ToastUtil.show(this, message === 'EMPTY_ALBUM' ? '暂无曲目' : (message || '加载专辑失败'));
    }
  }

  private async appendAlbum(album: Album): Promise<void> {
    try {
      const result: PlaylistAppendResult = await PlaybackService.appendAlbumToPlaylist(album);
      ToastUtil.show(this, playlistAppendMessage(result, album.title ?? album.name ?? '专辑'));
    } catch (err) {
      ToastUtil.show(this, (err as Error).message || '添加失败');
    }
  }

  @Builder
  private buildFooter() {
    ListPaginationFooter({ action: this.model.loadMoreAction, onAction: (): void => { void this.model.loadMore(true); } })
  }

  build() {
    List({ scroller: this.scroller }) {
      ListItemGroup() {
        if (this.model.albums.length === 0) {
          ListItem() { this.emptyContent() }
        } else {
          LazyForEach(this.model.albumRows, (album: Album) => {
            ListItem() {
              LibraryAlbumCard({
                album,
                onPlayAll: (selected: Album): void => { void this.playAlbum(selected); },
                onAppend: (selected: Album): void => { void this.appendAlbum(selected); }
              })
            }
            .margin({ bottom: LibraryGridLayout.mainAxisItemGap() })
            .onClick((): void => this.openAlbum(album))
          }, (album: Album): string => album.id)
        }
      }
      if (this.model.isLoadingMore || this.model.loadMoreAction !== 'none') {
        ListItemGroup({ footer: this.buildFooter })
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: UiTokens.LIBRARY_PAGE_HORIZONTAL_PADDING, right: UiTokens.LIBRARY_PAGE_HORIZONTAL_PADDING })
    .contentEndOffset(this.bottomOffset)
    .lanes(this.model.albums.length > 0 ? this.columns : 1, LibraryGridLayout.lanesGap())
    .cachedCount(2)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .onAreaChange((_oldValue, newValue): void => {
      const width: number = LibraryGridLayout.contentWidthFromListArea(this.getUIContext(), newValue.width);
      this.columns = LibraryGridLayout.resolveColumns(width);
    })
    .onReachEnd((): void => { void this.model.loadMore(); })
  }
}

@Component
export struct SearchPage {
  @Consume('appPathStack') private appPathStack: NavPathStack;
  @StorageProp('topRectHeight') private topInset: number = 0;
  @StorageProp('bottomRectHeight') private bottomInset: number = 0;
  @State private scope: BrowseSearchScope = 'songs';
  @State private draft: string = '';
  @State private submittedQuery: string = '';
  @State private music: MusicViewModel = new MusicViewModel();
  @State private albums: LibraryViewModel = new LibraryViewModel();
  private readonly scroller: Scroller = new Scroller();
  private readonly searchController: SearchController = new SearchController();

  aboutToDisappear(): void {
    this.music.reset();
    this.albums.reset();
  }

  private targetName(): string {
    return this.scope === 'albums' ? '专辑' : '歌曲';
  }

  private search(value: string): void {
    const query: string = value.trim();
    if (query.length === 0) {
      return;
    }
    this.searchController.stopEditing();
    this.draft = query;
    this.submittedQuery = query;
    this.scroller.scrollTo({ xOffset: 0, yOffset: 0 });
    if (this.scope === 'albums') {
      void this.albums.searchAlbums(query);
    } else {
      void this.music.searchSongs(query);
    }
  }

  private changeDraft(value: string): void {
    this.draft = value;
    if (value.length === 0 && this.submittedQuery.length > 0) {
      this.submittedQuery = '';
      this.music.reset();
      this.albums.reset();
    }
  }

  private errorMessage(): string {
    return this.scope === 'albums' ? this.albums.errorMessage : this.music.errorMessage;
  }

  private authExpired(): boolean {
    return this.scope === 'albums' ? this.albums.authExpired : this.music.authExpired;
  }

  @LocalBuilder
  buildStatus() {
    if (this.submittedQuery.length === 0) {
      EmptyState({ icon: '', title: `输入关键词搜索${this.targetName()}`, contentPaddingTop: 48 })
    } else if (this.scope === 'albums' ? this.albums.isLoading : this.music.isLoading) {
      LoadingState({ message: `正在搜索${this.targetName()}…` })
    } else if (this.errorMessage().length > 0) {
      ErrorState({
        message: this.errorMessage(),
        retryText: this.authExpired() ? '重新登录' : '重试',
        onRetryPress: (): void => {
          if (this.authExpired()) {
            this.appPathStack.replacePathByName('LoginPage', null);
          } else {
            this.search(this.submittedQuery);
          }
        }
      })
    } else {
      EmptyState({ icon: '', title: `未找到${this.targetName()}`, subtitle: '试试其他关键词', contentPaddingTop: 48 })
    }
  }

  @Builder
  private buildSearchInput() {
    Row() {
      Search({ value: this.draft, placeholder: `搜索${this.targetName()}`, controller: this.searchController })
        .width('100%')
        .height(UiTokens.LIBRARY_SEARCH_HEIGHT)
        .borderRadius(UiTokens.LIBRARY_SEARCH_HEIGHT / 2)
        .backgroundBlurStyle(GlassSurfaceHelper.BLUR_STYLE, GlassSurfaceHelper.BLUR_OPTIONS)
        .backgroundColor(UiTokens.COLOR_GLASS_BAR_BG)
        .border({ width: 1, color: UiTokens.COLOR_GLASS_BAR_BORDER })
        .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
        .placeholderColor(UiTokens.COLOR_TEXT_SECONDARY)
        .caretStyle({ color: UiTokens.COLOR_PRIMARY })
        .searchButton('搜索', { fontColor: UiTokens.COLOR_PRIMARY, fontSize: 14, autoDisable: true })
        .cancelButton({ style: CancelButtonStyle.INPUT })
        .enterKeyType(EnterKeyType.Search)
        .defaultFocus(true)
        .enableKeyboardOnFocus(true)
        .onChange((value: string, previewText?: PreviewText): void => {
          if (!previewText?.value) {
            this.changeDraft(value);
          }
        })
        .onSubmit((value: string): void => this.search(value))
    }
    .width('100%')
    .padding({ left: UiTokens.PAGE_HORIZONTAL_PADDING, right: UiTokens.PAGE_HORIZONTAL_PADDING })
  }

  @LocalBuilder
  buildContent() {
    Column({ space: UiTokens.SECTION_GAP }) {
      this.buildSearchInput()
      Stack() {
        if (this.scope === 'albums') {
          AlbumSearchResults({
            model: this.albums,
            scroller: this.scroller,
            emptyContent: this.buildStatus,
            bottomOffset: ImmersivePageOffsets.secondaryContentEnd(this.bottomInset)
          })
        } else {
          MusicListView({
            songs: this.music.songs,
            dataSource: this.music.songRows,
            scroller: this.scroller,
            variant: 'browse',
            emptyContent: this.buildStatus,
            bottomOffset: ImmersivePageOffsets.secondaryContentEnd(this.bottomInset),
            isLoadingMore: this.music.isLoadingMore,
            loadMoreAction: this.music.loadMoreAction,
            onReachEnd: (): void => { void this.music.loadMore(); },
            onLoadMoreAction: (): void => { void this.music.loadMore(true); }
          })
        }
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .padding({ top: ImmersivePageOffsets.secondaryContentTopPadding(this.topInset) })
    .linearGradient({
      angle: 160,
      colors: [[UiTokens.COLOR_BG_GRADIENT_TOP, 0], [UiTokens.COLOR_BG_GRADIENT_BOTTOM, 1]]
    })
  }

  build() {
    SecondaryHdsDestination({
      title: `搜索${this.targetName()}`,
      contentOwnsScroll: true,
      scroller: this.scroller,
      content: this.buildContent,
      onDestinationReady: (context: NavDestinationContext): void => {
        this.scope = context.pathInfo.param === 'albums' ? 'albums' : 'songs';
      }
    })
  }
}
