import { Song } from '../../api/SubsonicTypes';
import { PlaybackService } from '../../playback/PlaybackService';
import { BarToneSampler } from '../../ui/color/BarToneSampler';
import { UiTokens } from '../../ui/tokens/UiTokens';
import { BrowseSongRow } from './BrowseSongRow';
import { ListPaginationFooter } from './ListPaginationFooter';
import { buildSongDivider } from './SongListText';

@Builder
function emptyListContent() {
}

@Component
export struct MusicListView {
  @Prop @Watch('requestTone') songs: Song[] = [];
  @Prop toneTabIndex: number = -1;
  @Prop variant: 'album' | 'browse' = 'album';
  @Prop albumCoverArtId: string = '';
  @Prop showRemoveFromRecent: boolean = false;
  @Prop isLoadingMore: boolean = false;
  @Prop loadMoreFailed: boolean = false;
  @Prop bottomOffset: number = 0;
  @BuilderParam header: () => void = emptyListContent;
  @BuilderParam emptyContent: () => void = emptyListContent;
  scroller: Scroller = new Scroller();
  onReachEnd: () => void = () => {};
  onRetryLoadMore: () => void = () => {};
  onRemoveFromRecent: (songId: string) => void = (_songId: string) => {};

  private requestTone(): void {
    BarToneSampler.request(this.toneTabIndex);
  }

  private coverArtFor(song: Song): string {
    if (this.variant === 'browse' && song.coverArt !== undefined && song.coverArt.length > 0) {
      return song.coverArt;
    }
    return this.albumCoverArtId;
  }

  private playAt(index: number, song: Song): void {
    void PlaybackService.playQueue(this.songs, index, this.coverArtFor(song)).then(() => {
      PlaybackService.setPlaybackMode('listLoop');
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
          Repeat<Song>(this.songs)
            .each((entry: RepeatItem<Song>) => {
              ListItem() {
                Column() {
                  BrowseSongRow({
                    song: entry.item,
                    showArtist: this.variant === 'browse',
                    showCover: this.variant === 'browse',
                    coverArtId: this.coverArtFor(entry.item),
                    showRemoveFromRecent: this.showRemoveFromRecent,
                    onPlay: () => {
                      this.playAt(entry.index, entry.item);
                    },
                    onRemoveFromRecent: (songId: string) => {
                      this.onRemoveFromRecent(songId);
                    }
                  })

                  if (entry.index < this.songs.length - 1) {
                    buildSongDivider()
                  }
                }
                .width('100%')
              }
            })
            .key((song: Song, index: number) => `${song.id}_${index}`)
            .virtualScroll()
        }
      }

      if (this.isLoadingMore || this.loadMoreFailed) {
        ListItem() {
          ListPaginationFooter({ failed: this.loadMoreFailed, onRetry: this.onRetryLoadMore })
        }
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: UiTokens.PAGE_HORIZONTAL_PADDING, right: UiTokens.PAGE_HORIZONTAL_PADDING })
    .contentEndOffset(this.bottomOffset)
    .cachedCount(6)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .onDidScroll(() => {
      this.requestTone();
    })
    .onReachEnd(() => {
      this.onReachEnd();
    })
  }
}
