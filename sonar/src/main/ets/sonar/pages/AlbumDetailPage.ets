import { LengthMetrics } from '@kit.ArkUI';
import { AlbumDetailRouteParam } from '../api/SubsonicTypes';
import { AuthPhase } from '../auth/AuthSession';
import { AuthStore, SavedAuth } from '../auth/AuthStore';
import { AlbumDetailViewModel } from '../viewmodel/AlbumDetailViewModel';
import { LoadingState } from '../components/feedback/LoadingState';
import { ErrorState } from '../components/feedback/ErrorState';
import { EmptyState } from '../components/feedback/EmptyState';
import { AppButton } from '../components/buttons/AppButton';
import { CachedCoverImage } from '../components/lists/CachedCoverImage';
import { MusicListView } from '../components/lists/MusicListView';
import { SecondaryHdsDestination } from '../components/navigation/SecondaryHdsDestination';
import { playlistAppendMessage } from '../components/playlist/PlaylistMessages';
import { UiTokens } from '../ui/tokens/UiTokens';
import { ToastUtil } from '../common/ToastUtil';
import { PlaybackService } from '../playback/PlaybackService';
import { PlaylistAppendResult } from '../playback/PlaylistResults';
import { ImmersivePageOffsets } from '../ui/layout/ImmersivePageOffsets';

@Component
export struct AlbumDetailPage {
  @State vm: AlbumDetailViewModel = new AlbumDetailViewModel();
  @StorageProp('authPhase') @Watch('onAuthSnapshotChanged') private authPhase: AuthPhase = 'booting';
  @StorageProp('topRectHeight') private topInset: number = 0;
  @StorageProp('bottomRectHeight') private bottomInset: number = 0;
  @State private route: AlbumDetailRouteParam | null = null;
  @State private _playAllLoading: boolean = false;
  private readonly scroller: Scroller = new Scroller();

  private showToast(message: string): void {
    ToastUtil.show(this, message, 1600);
  }

  private albumTitle(): string {
    return this.vm.album?.title || this.vm.album?.name ||
      this.route?.album.title || this.route?.album.name || '未知专辑';
  }

  private artistLine(): string {
    const artist: string = this.vm.album?.artist || this.route?.album.artist || '未知歌手';
    return this.vm.album === null ? artist : `${artist} · ${this.vm.songs.length} 首`;
  }

  private coverArtId(): string {
    return this.vm.album?.coverArt || this.route?.album.coverArt || '';
  }

  @Builder
  private buildAlbumActions() {
    Flex({
      wrap: FlexWrap.Wrap,
      justifyContent: FlexAlign.Center,
      alignItems: ItemAlign.Center,
      space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(4) }
    }) {
      AppButton({
        text: '播放全部',
        buttonSize: 'content',
        symbolIcon: $r('sys.symbol.play_fill'),
        loading: this._playAllLoading,
        loadingText: '正在启动…',
        reserveLoadingWidth: true,
        onPressed: (): void => { void this.playAllAlbum(); }
      })
      AppButton({
        text: '添加到播放列表',
        variant: 'text',
        buttonSize: 'content',
        onPressed: (): void => { void this.appendAlbumToPlaylist(); }
      })
    }
    .width('100%')
    .constraintSize({ maxWidth: 360 })
    .margin({ top: UiTokens.SECTION_GAP })
  }

  private async appendAlbumToPlaylist(): Promise<void> {
    if (!this.belongsToActiveAccount(this.route) || this.vm.album === null || this.vm.songs.length === 0) {
      return;
    }
    const title: string = this.albumTitle();
    try {
      const result: PlaylistAppendResult = await PlaybackService.appendToPlaylist(this.vm.songs, this.coverArtId());
      this.showToast(playlistAppendMessage(result, title));
    } catch (err) {
      const message: string = (err as Error).message;
      this.showToast(message.length > 0 ? message : '添加失败');
    }
  }

  private async playAllAlbum(): Promise<void> {
    if (!this.belongsToActiveAccount(this.route) || this.vm.album === null || this.vm.songs.length === 0 ||
      this._playAllLoading) {
      return;
    }
    this._playAllLoading = true;
    try {
      await PlaybackService.playQueue(this.vm.songs, 0, this.coverArtId());
    } catch (err) {
      const message: string = (err as Error).message;
      this.showToast(message.length > 0 ? message : '播放专辑失败');
    } finally {
      this._playAllLoading = false;
    }
  }

  private belongsToActiveAccount(route: AlbumDetailRouteParam | null): boolean {
    const owner: SavedAuth | null = AuthStore.getInstance().getCredentials();
    return this.authPhase === 'authenticated' && route !== null && owner !== null &&
      route.ownerServer === owner.serverIdentity && route.ownerUsername === owner.username;
  }

  private onAuthSnapshotChanged(): void {
    if (this.route !== null && !this.belongsToActiveAccount(this.route)) {
      this.route = null;
      this.vm.reset();
    }
  }

  private openDestination(context: NavDestinationContext): void {
    const route: AlbumDetailRouteParam | null = (context.pathInfo.param as AlbumDetailRouteParam | undefined) ?? null;
    if (route === null || typeof route.album?.id !== 'string' || route.album.id.trim().length === 0 ||
      !this.belongsToActiveAccount(route)) {
      return;
    }
    this.route = route;
    this.loadAlbum();
  }

  private loadAlbum(): void {
    const route: AlbumDetailRouteParam | null = this.route;
    if (route !== null && this.belongsToActiveAccount(route) && !this.vm.isLoading) {
      void this.vm.load(route.album.id);
    }
  }

  aboutToDisappear(): void {
    this.vm.cancelLoad();
  }

  @LocalBuilder
  buildAlbumHeader() {
    Column() {
      if (this.coverArtId().length > 0) {
        CachedCoverImage({ coverArtId: this.coverArtId(), tileSize: 180, radius: 18 })
      } else {
        Column() {
          Text('♪')
            .fontSize(56)
            .fontColor(UiTokens.COLOR_TEXT_TERTIARY)
        }
        .width(180)
        .height(180)
        .borderRadius(18)
        .backgroundColor(UiTokens.COLOR_PLACEHOLDER_BG)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      }

      Text(this.albumTitle())
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
        .margin({ top: 14 })
        .width('100%')
        .textAlign(TextAlign.Center)
      Text(this.artistLine())
        .fontSize(13)
        .fontColor(UiTokens.COLOR_MUSIC_ARTIST)
        .margin({ top: 6 })
      if (this.vm.songs.length > 0) {
        this.buildAlbumActions()
      }
    }
    .width('100%')
    .padding({ top: 8, bottom: 14 })
    .alignItems(HorizontalAlign.Center)
  }

  @LocalBuilder
  buildListHeader() {
    Column() {
      this.buildAlbumHeader()
    }
    .width('100%')
    .padding({ top: ImmersivePageOffsets.secondaryContentTopPadding(this.topInset, 'hero') })
    .margin({ bottom: UiTokens.SECTION_GAP })
  }

  @LocalBuilder
  buildTrackStatus() {
    Row() {
      if (this.vm.album !== null) {
        EmptyState({ icon: '', title: '暂无曲目' })
      } else if (this.vm.isLoading) {
        LoadingState({ message: '正在加载专辑详情…' })
      } else {
        ErrorState({
          message: this.vm.errorMessage.length > 0 ? this.vm.errorMessage : '专辑详情加载失败',
          onRetryPress: () => this.loadAlbum()
        })
      }
    }
    .width('100%')
    .padding({ top: 12, bottom: 16 })
  }

  @LocalBuilder
  buildDestinationContent() {
    Column() {
      if (this.route !== null) {
        MusicListView({
          songs: this.vm.songs,
          dataSource: this.vm.songRows,
          scroller: this.scroller,
          header: this.buildListHeader,
          emptyContent: this.buildTrackStatus,
          albumCoverArtId: this.coverArtId(),
          bottomOffset: ImmersivePageOffsets.secondaryContentEnd(this.bottomInset) + 16
        })
      } else {
        Column() {
          EmptyState({ icon: '', title: '专辑详情不可用' })
        }
        .width('100%')
        .layoutWeight(1)
        .padding({
          top: ImmersivePageOffsets.secondaryContentTopPadding(this.topInset, 'hero'),
          bottom: ImmersivePageOffsets.secondaryContentEnd(this.bottomInset),
          left: UiTokens.PAGE_HORIZONTAL_PADDING,
          right: UiTokens.PAGE_HORIZONTAL_PADDING
        })
      }
    }
    .width('100%')
    .height('100%')
    .linearGradient({
      angle: 160,
      colors: [[UiTokens.COLOR_BG_GRADIENT_TOP, 0], [UiTokens.COLOR_BG_GRADIENT_BOTTOM, 1]]
    })
  }

  build() {
    SecondaryHdsDestination({
      title: '专辑',
      contentOwnsScroll: true,
      scroller: this.scroller,
      content: this.buildDestinationContent,
      onDestinationReady: (context: NavDestinationContext): void => this.openDestination(context)
    })
  }
}
