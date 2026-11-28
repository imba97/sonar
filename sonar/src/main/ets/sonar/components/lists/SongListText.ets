import { Song } from '../../api/SubsonicTypes';
import { AutoMarqueeText } from '../layout/AutoMarqueeText';
import { UiTokens } from '../../ui/tokens/UiTokens';

export const EMPTY_SONG: Song = {
  id: '',
  parent: '',
  isDir: false,
  title: '',
  album: '',
  artist: '',
  size: 0,
  duration: 0
};

export function formatTrackDuration(seconds: number): string {
  if (seconds <= 0) {
    return '--:--';
  }
  const totalSeconds: number = Math.floor(seconds);
  const hours: number = Math.floor(totalSeconds / 3600);
  const minutes: number = Math.floor((totalSeconds % 3600) / 60);
  const remainSeconds: number = totalSeconds % 60;
  const paddedMinutes: string = minutes < 10 ? `0${minutes}` : `${minutes}`;
  const paddedSeconds: string = remainSeconds < 10 ? `0${remainSeconds}` : `${remainSeconds}`;
  if (hours > 0) {
    return `${hours}:${paddedMinutes}:${paddedSeconds}`;
  }
  return `${minutes}:${paddedSeconds}`;
}

@Component
export struct SongListTitle {
  @Prop title: string = '';
  @Prop artist: string = '';
  @Prop highlighted: boolean = false;

  build() {
    AutoMarqueeText({
      text: this.title,
      fontSize: 14,
      fontWeight: this.highlighted ? FontWeight.Bold : FontWeight.Medium,
      fontColor: this.highlighted ? UiTokens.COLOR_PRIMARY : UiTokens.COLOR_TEXT_PRIMARY,
      secondaryText: this.artist,
      secondaryFontSize: 11,
      secondaryFontColor: UiTokens.COLOR_MUSIC_ARTIST,
      marqueeEnabled: this.highlighted
    })
  }
}

@Builder
export function buildSongDivider() {
  Row()
    .width('100%')
    .height(1)
    .backgroundColor(UiTokens.COLOR_CARD_BORDER)
    .opacity(0.45)
}
