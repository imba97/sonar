import { PlaylistListView } from './PlaylistListView';
import { PlaybackMode, PlaybackPhase, PlaybackSnapshot } from '../../playback/PlaybackSnapshot';
import { PlaylistSnapshot } from '../../playback/PlaylistSnapshot';
import { PlaybackService } from '../../playback/PlaybackService';
import { UiTokens } from '../../ui/tokens/UiTokens';

interface PlaybackModeMenuItem {
  value: string;
  action: () => void;
}

function labelOfMode(mode: PlaybackMode): string {
  switch (mode) {
    case 'listLoop':
      return '列表循环';
    case 'singleLoop':
      return '单曲循环';
    case 'random':
      return '随机播放';
    default:
      return '列表循环';
  }
}

const PLAYBACK_MODE_ORDER: PlaybackMode[] = ['listLoop', 'singleLoop', 'random'];

@Component
export struct PlaylistSheet {
  @StorageLink('playlist') @Watch('onPlaylistChanged') playlist: PlaylistSnapshot = PlaylistSnapshot.empty();
  @StorageLink('playback') playback: PlaybackSnapshot = PlaybackSnapshot.idle();
  @StorageProp('playbackTrackId') playingTrackId: string = '';
  @StorageProp('playbackPhase') playbackPhase: PlaybackPhase = 'idle';

  private onPlaylistChanged(): void {
    // PlaylistListView 内部通过 @Prop playlist 同步数据源
  }

  private currentModeLabel(): string {
    return labelOfMode(this.playback.mode);
  }

  private buildModeMenuItems(): PlaybackModeMenuItem[] {
    const items: PlaybackModeMenuItem[] = [];
    for (let i: number = 0; i < PLAYBACK_MODE_ORDER.length; i++) {
      const mode: PlaybackMode = PLAYBACK_MODE_ORDER[i];
      items.push({
        value: labelOfMode(mode),
        action: (): void => {
          PlaybackService.setPlaybackMode(mode);
        }
      });
    }
    return items;
  }

  build() {
    Column() {
      Row() {
        Row({ space: 8 }) {
          Text('播放列表')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
          Text(`${this.playlist.items.length} 首`)
            .fontSize(13)
            .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
        }
        .alignItems(VerticalAlign.Center)

        Text(this.currentModeLabel())
          .fontSize(13)
          .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
          .padding({ left: 8, right: 8 })
          .borderRadius(UiTokens.RADIUS_CHIP)
          .accessibilityText(`播放模式：${this.currentModeLabel()}`)
          .bindMenu(this.buildModeMenuItems())
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 0, bottom: 12 })
      .alignItems(VerticalAlign.Top)
      .justifyContent(FlexAlign.SpaceBetween)

      if (this.playlist.items.length === 0) {
        Column() {
          Text('播放列表为空')
            .fontSize(14)
            .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
          Text('从专辑菜单添加曲目，或点击歌曲开始播放')
            .fontSize(12)
            .fontColor(UiTokens.COLOR_TEXT_TERTIARY)
            .margin({ top: 8 })
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .padding({ left: 24, right: 24 })
      } else {
        PlaylistListView({
          playlist: this.playlist,
          highlightSongId: this.playingTrackId,
          playingTrackId: this.playingTrackId,
          playbackPhase: this.playbackPhase
        })
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 16, right: 16, bottom: 24 })
      }
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(UiTokens.COLOR_PAGE_BG)
  }
}
