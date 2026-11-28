import { PlaybackService } from '../../playback/PlaybackService';
import { PlaybackDisplayState } from '../../playback/PlaybackSnapshot';
import { PLAYBACK_DISPLAY_KEY } from '../../playback/PlaybackStore';
import { PLAYLIST_COUNT_KEY } from '../../playback/PlaylistStore';
import { PlaylistSheetController } from '../playlist/PlaylistSheetController';
import { UiTokens } from '../../ui/tokens/UiTokens';
import {
  BAR_TONE_FOREGROUND_KEY,
  BarToneForegroundColors,
  DEFAULT_BAR_TONE
} from '../../ui/color/BarToneStore';
import { AutoMarqueeText } from '../layout/AutoMarqueeText';
import { playbackStatusText } from '../playback/PlaybackControlAppearance';
import { MINI_BAR_COMPACT_KEY } from './MiniBarStateKeys';
import { MiniBarPlaybackControl } from './MiniBarPlaybackControl';

const TONE_ANIMATION_MS: number = 280;

@Component
export struct MiniBarRow {
  @StorageProp(BAR_TONE_FOREGROUND_KEY) private colors: BarToneForegroundColors = DEFAULT_BAR_TONE;
  @StorageProp(PLAYBACK_DISPLAY_KEY) private playback: PlaybackDisplayState = PlaybackDisplayState.idle();
  @StorageProp(PLAYLIST_COUNT_KEY) private playlistCount: number = 0;
  @StorageProp(MINI_BAR_COMPACT_KEY) @Watch('onCompactChange') private compact: boolean = true;

  private dragging: boolean = false;
  private readonly sheet: PlaylistSheetController = PlaylistSheetController.getInstance();

  aboutToDisappear(): void {
    this.cancelDrag();
  }

  private onCompactChange(): void {
    if (this.compact) {
      this.cancelDrag();
    }
  }

  private openPlaylist(): void {
    if (!this.compact && !this.dragging) {
      this.sheet.openAtDetent();
    }
  }

  private startDrag(): void {
    if (!this.compact && !this.sheet.isSheetOpen()) {
      this.dragging = true;
      this.sheet.beginDrag();
    }
  }

  private updateDrag(event: GestureEvent): void {
    if (this.dragging) {
      this.sheet.updateDragHeight(event.offsetY);
    }
  }

  private endDrag(event: GestureEvent): void {
    if (this.dragging) {
      this.dragging = false;
      this.sheet.endDrag(event.offsetY, event.velocityY);
    }
  }

  private cancelDrag(): void {
    if (this.dragging) {
      this.dragging = false;
      this.sheet.close();
    }
  }

  private title(): string {
    if (this.playback.showMiniPlayer) {
      return this.playback.track?.title || '未知曲目';
    }
    return this.playlistCount > 0 ? '播放列表' : '当前未播放音乐';
  }

  private pendingLabel(): string {
    return `${this.playlistCount} 首待播放`;
  }

  private trackAccessibilityLabel(): string {
    if (!this.playback.showMiniPlayer && this.playlistCount > 0) {
      return `打开播放列表，${this.pendingLabel()}`;
    }
    const status: string = playbackStatusText(this.playback);
    return `打开播放列表，${this.title()}${status.length > 0 ? `，${status}` : ''}`;
  }

  @Builder
  private trackText() {
    Column({ space: UiTokens.MINI_BAR_TEXT_LINE_GAP }) {
      AutoMarqueeText({
        text: this.title(),
        fontSize: UiTokens.MINI_BAR_TITLE_FONT_SIZE,
        fontWeight: FontWeight.Medium,
        fontColor: this.playback.showMiniPlayer || this.playlistCount > 0 ? this.colors.barPrimary : this.colors.tabInactive
      })
        .width('100%')
        .height(UiTokens.MINI_BAR_TITLE_LINE_HEIGHT)
        .animation({ duration: TONE_ANIMATION_MS, curve: Curve.EaseInOut })
      if (this.playback.showMiniPlayer || this.playlistCount > 0) {
        Text(this.playback.showMiniPlayer ?
          playbackStatusText(this.playback) || this.playback.track?.artist || '未知歌手' : this.pendingLabel())
          .fontSize(UiTokens.MINI_BAR_ARTIST_FONT_SIZE)
          .fontColor(this.colors.barSecondary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .animation({ duration: TONE_ANIMATION_MS, curve: Curve.EaseInOut })
      }
    }
    .layoutWeight(1)
    .flexShrink(1)
    .alignItems(HorizontalAlign.Start)
    .justifyContent(FlexAlign.Center)
    .hitTestBehavior(this.compact ? HitTestMode.None : HitTestMode.Default)
    .accessibilityGroup(!this.compact)
    .accessibilityText(this.compact ? '' : this.trackAccessibilityLabel())
    .onClick(() => {
      this.openPlaylist();
    })
    .priorityGesture(
      PanGesture({ direction: PanDirection.Vertical, distance: 6 })
        .onActionStart(() => { this.startDrag(); })
        .onActionUpdate((event: GestureEvent) => { this.updateDrag(event); })
        .onActionEnd((event: GestureEvent) => { this.endDrag(event); })
        .onActionCancel(() => { this.cancelDrag(); })
    )
  }

  @Builder
  private nextButton() {
    Column() {
      Image($r('app.media.cb_next'))
        .width(22)
        .height(22)
        .fillColor(this.colors.barPrimary)
        .animation({ duration: TONE_ANIMATION_MS, curve: Curve.EaseInOut })
    }
    .width(UiTokens.MINI_PLAYER_ACTION_TOUCH_SIZE)
    .height(UiTokens.MINI_PLAYER_ACTION_TOUCH_SIZE)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .accessibilityText('下一首')
    .margin({ right: UiTokens.MINI_BAR_HORIZONTAL_INSET })
    .onClick(() => {
      void PlaybackService.playNext(true);
    })
  }

  build() {
    Row({ space: UiTokens.MINI_PLAYER_CAPSULE_CONTENT_GAP }) {
      MiniBarPlaybackControl({ compact: this.compact, idleIconColor: this.colors.tabInactive })
      this.trackText()
      if (!this.compact && this.playback.showMiniPlayer) {
        this.nextButton()
      }
    }
    .width('100%')
    .height(UiTokens.FLOATING_TAB_BAR_HEIGHT)
    .alignItems(VerticalAlign.Center)
    .clip(true)
    .hitTestBehavior(this.compact ? HitTestMode.None : HitTestMode.Default)
  }
}
