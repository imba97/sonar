import { Song } from '../../api/SubsonicTypes';
import { PlaybackService } from '../../playback/PlaybackService';
import { PlaybackPhase } from '../../playback/PlaybackSnapshot';
import { UiTokens } from '../../ui/tokens/UiTokens';
import { buildSongDivider, EMPTY_SONG, formatTrackDuration, SongListTitle } from '../lists/SongListText';

@Reusable
@Component
export struct PlaylistSongRow {
  @Prop song: Song = EMPTY_SONG;
  @Prop entryId: number = -1;
  @Prop highlighted: boolean = false;
  @Prop playbackPhase: PlaybackPhase = 'idle';
  @Prop showArtist: boolean = false;
  @Prop isLast: boolean = false;

  private trailingMetaText(): string {
    if (this.highlighted && this.playbackPhase === 'playing') {
      return '正在播放';
    }
    return formatTrackDuration(this.song.duration);
  }

  @Builder
  private buildSwipeDelete() {
    Row() {
      Text('删除')
        .fontSize(14)
        .fontColor($r('app.color.sonar_button_danger_fg'))
    }
    .width(72)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .backgroundColor($r('app.color.sonar_button_danger_bg'))
    .onClick(() => {
      void PlaybackService.removePlaylistEntry(this.entryId);
    })
  }

  build() {
    ListItem() {
      Column() {
        Row() {
          SongListTitle({
            title: this.song.title,
            artist: this.showArtist ? (this.song.artist || '未知歌手') : '',
            highlighted: this.highlighted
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
          void PlaybackService.playPlaylistEntry(this.entryId);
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
