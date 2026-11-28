import { OuterScreenCoverStack } from '../components/playback/OuterScreenCoverStack';
import { OuterScreenProgressBar } from '../components/playback/OuterScreenProgressBar';
import { playbackStatusText } from '../components/playback/PlaybackControlAppearance';
import { PlaybackDisplayState } from '../playback/PlaybackSnapshot';
import { PLAYBACK_DISPLAY_KEY } from '../playback/PlaybackStore';
import { UiTokens } from '../ui/tokens/UiTokens';

@Component
export struct OuterScreenPlayerPage {
  @StorageProp('topRectHeight') topInset: number = 0;
  @StorageProp('bottomRectHeight') bottomInset: number = 0;
  @StorageProp(PLAYBACK_DISPLAY_KEY) private playback: PlaybackDisplayState = PlaybackDisplayState.idle();
  @State private containerWidth: number = 360;
  @State private containerHeight: number = 360;

  private coverDiscSize(): number {
    const minEdge: number = Math.min(this.containerWidth, this.containerHeight);
    if (minEdge <= 0) {
      return 220;
    }
    return Math.floor(minEdge * UiTokens.OUTER_SCREEN_COVER_SIZE_RATIO);
  }

  build() {
    Column() {
      Blank()
        .layoutWeight(1)

      OuterScreenCoverStack({ discSize: this.coverDiscSize() })

      Column() {
        if (playbackStatusText(this.playback).length > 0) {
          Text(playbackStatusText(this.playback))
            .fontSize(14)
            .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
        }
      }
      .constraintSize({ minHeight: UiTokens.OUTER_SCREEN_COVER_PROGRESS_GAP })
      .justifyContent(FlexAlign.Center)

      OuterScreenProgressBar({ barWidth: this.coverDiscSize() })

      Blank()
        .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .padding({
      top: this.topInset,
      bottom: this.bottomInset
    })
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .onAreaChange((_oldValue, newValue) => {
      let widthVp: number = 0;
      let heightVp: number = 0;
      if (typeof newValue.width === 'number') {
        widthVp = newValue.width;
      }
      if (typeof newValue.height === 'number') {
        heightVp = newValue.height;
      }
      if (widthVp > 0 && widthVp !== this.containerWidth) {
        this.containerWidth = widthVp;
      }
      if (heightVp > 0 && heightVp !== this.containerHeight) {
        this.containerHeight = heightVp;
      }
    })
  }
}
