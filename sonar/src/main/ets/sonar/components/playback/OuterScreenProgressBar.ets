import { PlaybackSeekTarget, PlaybackService } from '../../playback/PlaybackService';
import { PlaybackSnapshot } from '../../playback/PlaybackSnapshot';
import { PLAYBACK_SNAPSHOT_KEY } from '../../playback/PlaybackStore';
import { OuterScreenPalette, OuterScreenTheme } from '../../ui/adaptation/OuterScreenTheme';
import { UiTokens } from '../../ui/tokens/UiTokens';

@Component
export struct OuterScreenProgressBar {
  @Prop @Watch('resetDrag') barWidth: number = 200;
  @StorageProp(PLAYBACK_SNAPSHOT_KEY) @Watch('onPlaybackChanged') private playback: PlaybackSnapshot = PlaybackSnapshot.idle();
  @StorageLink('currentColorMode') currentColorMode: number = 0;
  @State private dragRatio: number = 0;
  @State private dragFingerId: number = -1;
  private seekTarget: PlaybackSeekTarget | null = null;

  private palette(): OuterScreenPalette {
    return OuterScreenTheme.palette(OuterScreenTheme.isDarkUi(this.currentColorMode));
  }

  private hasTrackDuration(): boolean {
    return (this.playback.display.track?.durationMs ?? 0) > 0;
  }

  private progressRatio(): number {
    const durationMs: number = this.playback.display.track?.durationMs ?? 0;
    return durationMs > 0 ? this.clampRatio(this.playback.positionMs / durationMs) : 0;
  }

  private trackWidthVp(): number {
    return this.barWidth * UiTokens.OUTER_SCREEN_PROGRESS_WIDTH_RATIO;
  }

  private activeRatio(): number {
    if (this.dragFingerId >= 0) {
      return this.dragRatio;
    }
    return this.progressRatio();
  }

  private fillWidthVp(trackWidth: number, ratio: number): number {
    return ratio * trackWidth;
  }

  private thumbLeftVp(trackWidth: number, ratio: number): number {
    const thumbSize: number = UiTokens.OUTER_SCREEN_PROGRESS_THUMB_SIZE;
    return Math.max(0, Math.min(trackWidth - thumbSize, ratio * trackWidth - thumbSize / 2));
  }

  private resetDrag(): void {
    this.seekTarget = null;
    this.dragFingerId = -1;
  }

  private onPlaybackChanged(): void {
    if (this.seekTarget !== null && (!this.playback.display.canSeek() || !this.seekTarget.isCurrent())) {
      this.resetDrag();
    }
  }

  private clampRatio(raw: number): number {
    return Math.max(0, Math.min(1, raw));
  }

  private startDrag(touch: TouchObject | undefined, trackWidth: number): void {
    if (this.seekTarget !== null || touch === undefined) {
      return;
    }
    const target: PlaybackSeekTarget | null = PlaybackService.beginSeek();
    if (target !== null) {
      this.seekTarget = target;
      this.dragRatio = this.clampRatio(touch.x / trackWidth);
      this.dragFingerId = touch.id;
    }
  }

  private handleTouch(event: TouchEvent, trackWidth: number): void {
    const durationMs: number = this.playback.display.track?.durationMs ?? 0;
    if (event.type === TouchType.Cancel || !this.playback.display.canSeek() || trackWidth <= 0) {
      this.resetDrag();
      return;
    }
    if (event.type === TouchType.Down) {
      this.startDrag(event.changedTouches[0], trackWidth);
      return;
    }
    const target: PlaybackSeekTarget | null = this.seekTarget;
    if (target === null || !target.isCurrent()) {
      this.resetDrag();
      return;
    }
    const touch: TouchObject | undefined = event.changedTouches.find((point: TouchObject): boolean =>
      point.id === this.dragFingerId);
    if (touch === undefined) {
      if (event.type === TouchType.Up && event.changedTouches.length === 0) {
        this.resetDrag();
      }
      return;
    }
    const ratio: number = this.clampRatio(touch.x / trackWidth);
    if (event.type === TouchType.Move) {
      this.dragRatio = ratio;
    } else if (event.type === TouchType.Up) {
      this.resetDrag();
      void target.seekTo(Math.floor(durationMs * ratio));
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Stack({ alignContent: Alignment.Start }) {
        Row()
          .width(this.trackWidthVp())
          .height(UiTokens.OUTER_SCREEN_PROGRESS_HEIGHT)
          .backgroundColor(this.palette().progressTrack)
          .borderRadius(UiTokens.OUTER_SCREEN_PROGRESS_HEIGHT)
          .position({
            x: 0,
            y: (UiTokens.OUTER_SCREEN_PROGRESS_TOUCH_HEIGHT - UiTokens.OUTER_SCREEN_PROGRESS_HEIGHT) / 2
          })

        if (this.hasTrackDuration() && this.fillWidthVp(this.trackWidthVp(), this.activeRatio()) > 0) {
          Row()
            .width(this.fillWidthVp(this.trackWidthVp(), this.activeRatio()))
            .height(UiTokens.OUTER_SCREEN_PROGRESS_HEIGHT)
            .backgroundColor(this.palette().progressFill)
            .borderRadius(UiTokens.OUTER_SCREEN_PROGRESS_HEIGHT)
            .position({
              x: 0,
              y: (UiTokens.OUTER_SCREEN_PROGRESS_TOUCH_HEIGHT - UiTokens.OUTER_SCREEN_PROGRESS_HEIGHT) / 2
            })
            .animation(this.dragFingerId >= 0 ? { duration: 0 } : { duration: 180, curve: Curve.Linear })
        }

        if (this.hasTrackDuration()) {
          Row()
            .width(UiTokens.OUTER_SCREEN_PROGRESS_THUMB_SIZE)
            .height(UiTokens.OUTER_SCREEN_PROGRESS_THUMB_SIZE)
            .borderRadius(UiTokens.OUTER_SCREEN_PROGRESS_THUMB_SIZE / 2)
            .backgroundColor(this.palette().progressThumb)
            .shadow({
              radius: 6,
              color: '#66000000',
              offsetX: 0,
              offsetY: 1
            })
            .position({
              x: this.thumbLeftVp(this.trackWidthVp(), this.activeRatio()),
              y: (UiTokens.OUTER_SCREEN_PROGRESS_TOUCH_HEIGHT - UiTokens.OUTER_SCREEN_PROGRESS_THUMB_SIZE) / 2
            })
            .animation(this.dragFingerId >= 0 ? { duration: 0 } : { duration: 180, curve: Curve.Linear })
        }
      }
      .width(this.trackWidthVp())
      .height(UiTokens.OUTER_SCREEN_PROGRESS_TOUCH_HEIGHT)
    }
    .width(this.trackWidthVp())
    .height(UiTokens.OUTER_SCREEN_PROGRESS_TOUCH_HEIGHT)
    .opacity(this.playback.display.canSeek() ? 1 : 0.45)
    .onTouch((event: TouchEvent) => {
      this.handleTouch(event, this.trackWidthVp());
    })
  }
}
