import { Song } from '../../api/SubsonicTypes';
import { PlaybackService } from '../../playback/PlaybackService';
import { PlaybackPhase } from '../../playback/PlaybackSnapshot';
import { UiTokens } from '../../ui/tokens/UiTokens';
import { buildSongDivider, EMPTY_SONG, formatTrackDuration, SongListTitle } from '../lists/SongListText';

@Reusable
@Component
export struct PlaylistSongRow {
  @Prop song: Song = EMPTY_SONG;
  @Prop index: number = 0;
  @Prop highlightSongId: string = '';
  @Prop playingTrackId: string = '';
  @Prop playbackPhase: PlaybackPhase = 'idle';
  @Prop showArtist: boolean = false;
  @Prop isLast: boolean = false;

  private isHighlighted(): boolean {
    return this.highlightSongId.length > 0 && this.song.id === this.highlightSongId;
  }

  private isNowPlaying(): boolean {
    return this.playingTrackId.length > 0 &&
      this.song.id === this.playingTrackId &&
      this.playbackPhase === 'playing';
  }

  private trailingMetaText(): string {
    if (this.isNowPlaying()) {
      return '正在播放';
    }
    return formatTrackDuration(this.song.duration);
  }

  @Builder
  private buildSwipeDelete() {
    Row() {
      Text('删除')
        .fontSize(14)
        .fontColor(Color.White)
    }
    .width(72)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .backgroundColor(UiTokens.COLOR_DANGER)
    .onClick(() => {
      void PlaybackService.removeFromPlaylist(this.index);
    })
  }

  build() {
    ListItem() {
      Column() {
        Row() {
          SongListTitle({
            title: this.song.title,
            artist: this.showArtist ? (this.song.artist || '未知歌手') : '',
            highlighted: this.isHighlighted()
          })
            .layoutWeight(1)
            .height(UiTokens.MUSIC_LIST_TITLE_HEIGHT)
            .flexShrink(1)
            .margin({ right: UiTokens.MUSIC_LIST_TEXT_TRAILING_GAP })

          Text(this.trailingMetaText())
            .fontSize(11)
            .fontColor(UiTokens.COLOR_TEXT_TERTIARY)
            .maxLines(1)
            .flexShrink(0)
        }
        .width('100%')
        .padding({ top: 14, bottom: 14 })
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          void PlaybackService.playFromPlaylistIndex(this.index);
        })

        if (!this.isLast) {
          buildSongDivider()
        }
      }
      .width('100%')
    }
    .swipeAction({
      end: {
        builder: (): void => {
          this.buildSwipeDelete();
        }
      }
    })
  }
}
