import { Song } from '../api/SubsonicTypes';
import { AuthPhase } from '../auth/AuthSession';
import { SongCache } from '../cache/SongCache';
import { EmptyState } from '../components/feedback/EmptyState';
import { MusicListView } from '../components/lists/MusicListView';
import { SecondaryHdsDestination } from '../components/navigation/SecondaryHdsDestination';
import { ImmersivePageOffsets } from '../ui/layout/ImmersivePageOffsets';
import { ListDataSource } from '../ui/layout/ListDataSource';
import { UiTokens } from '../ui/tokens/UiTokens';

@Component
export struct OfflineSongsPage {
  @Consume('appPathStack') private appPathStack: NavPathStack;
  @StorageLink('rootTabIndex') private rootTabIndex: number = 0;
  @StorageProp('authPhase') @Watch('reloadSongs') private authPhase: AuthPhase = 'booting';
  @StorageProp('songCacheOfflineRevision') @Watch('reloadSongs') private offlineRevision: number = 0;
  @StorageProp('topRectHeight') private topInset: number = 0;
  @StorageProp('bottomRectHeight') private bottomInset: number = 0;
  @State private songs: Song[] = [];
  private readonly rows: ListDataSource<Song> = new ListDataSource<Song>();
  private readonly scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.reloadSongs();
  }

  private reloadSongs(): void {
    const saved: Song[] = this.authPhase === 'authenticated' ? SongCache.savedSongs() : [];
    const previous: Song[] = this.rows.items;
    if (saved.length === previous.length && saved.every((song: Song, index: number): boolean => song === previous[index])) {
      return;
    }
    this.songs = saved;
    this.rows.updateWithSplice(saved, (left: Song, right: Song): boolean => left === right);
  }

  @LocalBuilder
  private buildHeader() {
    Blank()
      .height(ImmersivePageOffsets.secondaryContentTopPadding(this.topInset))
  }

  @LocalBuilder
  private buildEmptyState() {
    EmptyState({
      icon: '',
      title: this.authPhase === 'authenticated' ? '暂无离线歌曲' : '登录后查看离线歌曲',
      subtitle: this.authPhase === 'authenticated' ? '在歌曲的更多操作里，选择下载到本地或保留离线。' : '',
      actionText: this.authPhase === 'authenticated' ? '浏览歌曲' : '',
      onAction: (): void => {
        this.rootTabIndex = 0;
        this.appPathStack.pop();
      }
    })
  }

  @LocalBuilder
  private buildContent() {
    Column() {
      MusicListView({
        songs: this.songs,
        dataSource: this.rows,
        scroller: this.scroller,
        variant: 'offline',
        header: this.buildHeader,
        emptyContent: this.buildEmptyState,
        bottomOffset: ImmersivePageOffsets.secondaryContentEnd(this.bottomInset)
      })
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
      title: '离线歌曲',
      contentOwnsScroll: true,
      scroller: this.scroller,
      content: this.buildContent
    })
  }
}
