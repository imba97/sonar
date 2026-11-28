import { Song } from '../../api/SubsonicTypes';
import { ToastUtil } from '../../common/ToastUtil';
import { OfflineFileMissingError } from '../../playback/OfflinePlaybackQueue';
import { PlaybackService } from '../../playback/PlaybackService';
import { BarToneSampler } from '../../ui/color/BarToneSampler';
import { UiTokens } from '../../ui/tokens/UiTokens';
import { ListDataSource } from '../../ui/layout/ListDataSource';
import { LoadMoreAction } from '../../viewmodel/ResultPager';
import { BrowseSongRow } from './BrowseSongRow';
import { ListPaginationFooter } from './ListPaginationFooter';
import { buildSongDivider } from './SongListText';

@Builder
function emptyListContent() {
}

@Component
export struct MusicListView {
  @Prop @Watch('requestTone') songs: Song[] = [];
  @Prop stableRows: boolean = false;
  @Prop toneTabIndex: number = -1;
  @Prop variant: 'album' | 'browse' | 'offline' = 'album';
  @Prop albumCoverArtId: string = '';
  @Prop showRemoveFromRecent: boolean = false;
  @Prop isLoadingMore: boolean = false;
  @Prop loadMoreAction: LoadMoreAction = 'none';
  @Prop bottomOffset: number = 0;
  @BuilderParam header: () => void = emptyListContent;
  @BuilderParam emptyContent: () => void = emptyListContent;
  dataSource: ListDataSource<Song> = new ListDataSource<Song>();
  scroller: Scroller = new Scroller();
  onReachEnd: () => void = () => {};
  onLoadMoreAction: () => void = () => {};
  onRemoveFromRecent: (song: Song) => void = (_song: Song) => {};

  private requestTone(): void {
    BarToneSampler.request(this.toneTabIndex);
  }

  private coverArtFor(song: Song): string {
    return this.variant === 'album' ? this.albumCoverArtId : (song.coverArt || this.albumCoverArtId);
  }

  private usesStableSongRows(): boolean {
    return this.stableRows || this.variant === 'offline' || this.showRemoveFromRecent;
  }

  private playSong(song: Song, index: number): void {
    const songs: Song[] = this.dataSource.items;
    const currentIndex: number = songs[index]?.id === song.id ? index :
      songs.findIndex((item: Song): boolean => item.id === song.id);
    if (currentIndex < 0) {
      return;
    }
    void PlaybackService.playQueue(songs, currentIndex, this.albumCoverArtId, this.variant === 'offline')
      .catch((err: Error): void => {
        ToastUtil.show(this, err instanceof OfflineFileMissingError ? '离线文件已不存在或损坏' : '播放失败，请重试');
      });
  }

  @Builder
  private buildHeader() {
    this.header()
  }

  build() {
    List({ scroller: this.scroller }) {
      ListItemGroup({ header: this.buildHeader }) {
        if (this.songs.length === 0) {
          ListItem() {
            this.emptyContent()
          }
        } else {
          LazyForEach(this.dataSource, (song: Song, index: number) => {
            ListItem() {
              Column() {
                BrowseSongRow({
                  song: song,
                  showArtist: this.variant !== 'album',
                  showCover: this.variant !== 'album',
                  coverCacheOnly: this.variant === 'offline',
                  showCacheStatus: this.variant !== 'offline',
                  coverArtId: this.coverArtFor(song),
                  showRemoveFromRecent: this.showRemoveFromRecent,
                  onPlay: () => {
                    this.playSong(song, index);
                  },
                  onRemoveFromRecent: this.onRemoveFromRecent
                })

                if (this.usesStableSongRows() ? song.id !== this.songs[this.songs.length - 1]?.id :
                  index < this.songs.length - 1) {
                  buildSongDivider()
                }
              }
              .width('100%')
            }
          }, (song: Song, index: number) => this.usesStableSongRows() ? song.id : `${song.id}_${index}`)
        }
      }

      if (this.isLoadingMore || this.loadMoreAction !== 'none') {
        ListItem() {
          ListPaginationFooter({ action: this.loadMoreAction, onAction: this.onLoadMoreAction })
        }
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: UiTokens.PAGE_HORIZONTAL_PADDING, right: UiTokens.PAGE_HORIZONTAL_PADDING })
    .contentEndOffset(this.bottomOffset)
    .cachedCount(6)
    .maintainVisibleContentPosition(this.usesStableSongRows())
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .onDidScroll((offset: number) => {
      if (offset !== 0) {
        BarToneSampler.requestAfterScroll(this.toneTabIndex);
      }
    })
    .onReachEnd(() => {
      this.onReachEnd();
    })
  }
}
