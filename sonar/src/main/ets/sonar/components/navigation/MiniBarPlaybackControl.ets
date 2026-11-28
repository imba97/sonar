import { PlaybackService } from '../../playback/PlaybackService';
import { PlaybackDisplayState } from '../../playback/PlaybackSnapshot';
import { PLAYBACK_DISPLAY_KEY } from '../../playback/PlaybackStore';
import { UiTokens } from '../../ui/tokens/UiTokens';
import { MiniBarCoverDisc } from './MiniBarCoverDisc';

@Component
export struct MiniBarPlaybackControl {
  @Prop idleIconColor: string = '#282A32';
  @Prop @Watch('syncControl') compact: boolean = true;
  @StorageProp(PLAYBACK_DISPLAY_KEY) @Watch('syncControl')
  private playback: PlaybackDisplayState = PlaybackDisplayState.idle();
  @State private badgeOpacity: number = 0;

  private hideTimer: number = -1;
  private trackId: string = '';
  private wasPlaying: boolean = false;
  private wasReady: boolean = false;

  aboutToAppear(): void {
    this.syncControl();
  }

  aboutToDisappear(): void {
    this.clearHideTimer();
  }

  private canToggle(): boolean {
    return !this.compact && this.playback.showMiniPlayer;
  }

  private canShowIcon(): boolean {
    return this.canToggle() && (this.playback.phase === 'idle' || !this.playback.isCoverLoading());
  }

  private syncControl(): void {
    const trackId: string = this.playback.track?.id ?? '';
    const ready: boolean = this.canShowIcon();
    const playing: boolean = this.playback.isPlaying();
    if (trackId !== this.trackId || this.compact) {
      this.wasReady = false;
      this.clearHideTimer();
      this.badgeOpacity = 0;
    }
    this.trackId = trackId;
    if (!ready) {
      this.clearHideTimer();
      this.badgeOpacity = 0;
      return;
    }
    if (!playing) {
      this.clearHideTimer();
      this.badgeOpacity = 1;
    } else if (this.wasReady && !this.wasPlaying) {
      this.showBriefly();
    }
    this.wasPlaying = playing;
    this.wasReady = true;
  }

  private clearHideTimer(): void {
    if (this.hideTimer >= 0) {
      clearTimeout(this.hideTimer);
      this.hideTimer = -1;
    }
  }

  private showBriefly(): void {
    this.clearHideTimer();
    this.badgeOpacity = 1;
    this.hideTimer = setTimeout((): void => {
      this.hideTimer = -1;
      this.badgeOpacity = 0;
    }, UiTokens.MINI_BAR_COVER_CONTROL_HIDE_DELAY_MS);
  }

  private async toggle(): Promise<void> {
    if (this.canToggle()) {
      await PlaybackService.toggle();
    }
  }

  private accessibilityLabel(): string {
    if (this.playback.hasFailed()) {
      return '重试播放';
    }
    if (this.playback.isProgressFrozen()) {
      return '切换播放状态';
    }
    return this.playback.isPlaying() ? '暂停' : '播放';
  }

  private badgeIcon(): Resource {
    if (this.playback.hasFailed()) {
      return $r('app.media.ic_refresh_rounded');
    }
    return this.playback.isPlaying() ? $r('app.media.cb_pause') : $r('app.media.cb_play');
  }

  @Builder
  private playbackBadge() {
    if (this.canShowIcon()) {
      Stack({ alignContent: Alignment.Center }) {
        Image(this.badgeIcon())
          .width(UiTokens.MINI_BAR_COVER_PLAY_ICON_SIZE)
          .height(UiTokens.MINI_BAR_COVER_PLAY_ICON_SIZE)
          .fillColor(UiTokens.COLOR_TEXT_ON_BRAND)
      }
      .width(UiTokens.FLOATING_TAB_BAR_HEIGHT - 2 * UiTokens.MINI_BAR_BALL_COVER_INSET)
      .aspectRatio(1)
      .borderRadius('50%')
      .backgroundColor(UiTokens.COLOR_OVERLAY_SCRIM)
      .opacity(this.badgeOpacity)
      .animation({ duration: UiTokens.MINI_BAR_COVER_CONTROL_FADE_MS, curve: Curve.EaseOut })
      .hitTestBehavior(HitTestMode.None)
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      MiniBarCoverDisc({ idleIconColor: this.idleIconColor })
      this.playbackBadge()
    }
    .width(UiTokens.FLOATING_TAB_BAR_HEIGHT)
    .height(UiTokens.FLOATING_TAB_BAR_HEIGHT)
    .flexShrink(0)
    .accessibilityLevel(this.canToggle() ? 'yes' : 'no')
    .accessibilityText(this.canToggle() ? this.accessibilityLabel() : '')
    .hitTestBehavior(this.compact ? HitTestMode.None : HitTestMode.Default)
    .onClick(() => {
      void this.toggle();
    })
  }
}
