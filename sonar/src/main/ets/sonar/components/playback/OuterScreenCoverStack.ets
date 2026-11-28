import { AuthStore } from '../../auth/AuthStore';
import { ToastUtil } from '../../common/ToastUtil';
import { PlaybackService } from '../../playback/PlaybackService';
import { PlaybackDisplayState } from '../../playback/PlaybackSnapshot';
import { PLAYBACK_DISPLAY_KEY } from '../../playback/PlaybackStore';
import { OuterScreenPalette, OuterScreenTheme } from '../../ui/adaptation/OuterScreenTheme';
import { UiTokens } from '../../ui/tokens/UiTokens';
import { PlaybackCoverDisc } from './PlaybackCoverDisc';
import { playbackControlAppearance } from './PlaybackControlAppearance';

@Component
export struct OuterScreenCoverStack {
  @Prop discSize: number = 220;
  @StorageProp(PLAYBACK_DISPLAY_KEY) private playback: PlaybackDisplayState = PlaybackDisplayState.idle();
  @StorageLink('currentColorMode') currentColorMode: number = 0;

  private palette(): OuterScreenPalette {
    return OuterScreenTheme.palette(OuterScreenTheme.isDarkUi(this.currentColorMode));
  }

  private coverArtId(): string {
    if (this.playback.track === null) {
      return '';
    }
    return this.playback.track.coverArtId;
  }

  private trackId(): string {
    if (this.playback.track === null) {
      return '';
    }
    return this.playback.track.id;
  }

  private onPlayPauseTap(): void {
    if (!AuthStore.getInstance().isLoggedIn()) {
      ToastUtil.show(this, '请先登录');
      return;
    }
    void PlaybackService.toggle();
  }

  @Builder
  private playPauseOverlay() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width(UiTokens.OUTER_SCREEN_PLAY_MASK_SIZE)
        .height(UiTokens.OUTER_SCREEN_PLAY_MASK_SIZE)
        .borderRadius(UiTokens.OUTER_SCREEN_PLAY_MASK_SIZE / 2)
        .backgroundColor(UiTokens.PLAYBACK_CONTROL_SCRIM)
      Image(playbackControlAppearance(this.playback).icon)
        .width(UiTokens.OUTER_SCREEN_PLAY_ICON_SIZE)
        .height(UiTokens.OUTER_SCREEN_PLAY_ICON_SIZE)
        .fillColor(UiTokens.COLOR_TEXT_ON_BRAND)
    }
    .width(UiTokens.OUTER_SCREEN_PLAY_MASK_SIZE)
    .height(UiTokens.OUTER_SCREEN_PLAY_MASK_SIZE)
    .zIndex(2)
    .onClick(() => {
      this.onPlayPauseTap();
    })
    .accessibilityText(playbackControlAppearance(this.playback).label)
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      PlaybackCoverDisc({
        discSize: this.discSize,
        coverArtId: this.coverArtId(),
        coverRevision: this.playback.coverRevision,
        trackId: this.trackId(),
        spinning: this.playback.isPlaying(),
        showCover: this.playback.showMiniPlayer,
        idleIconColor: this.palette().idleCoverIcon
      })

      this.playPauseOverlay()
    }
    .width(this.discSize)
    .height(this.discSize)
  }
}
