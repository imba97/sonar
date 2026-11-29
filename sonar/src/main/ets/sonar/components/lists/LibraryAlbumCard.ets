import { Album } from '../../api/SubsonicTypes';
import { CardContainer } from '../layout/CardContainer';
import { UiTokens } from '../../ui/tokens/UiTokens';
import { BarToneSampler } from '../../ui/color/BarToneSampler';
import { MoreMenuIconButton } from '../buttons/MoreMenuIconButton';
import { CachedCoverImage } from './CachedCoverImage';

@Component
export struct LibraryAlbumCard {
  @Prop album: Album = { id: '', artist: '', artistId: '' };
  @Prop toneTabIndex: number = 1;
  onPlayAll: (album: Album) => void = (_album: Album) => {};
  onAppend: (album: Album) => void = (_album: Album) => {};

  @Builder
  private buildAlbumCover() {
    Stack({ alignContent: Alignment.TopEnd }) {
      if (this.album.coverArt !== undefined && this.album.coverArt.length > 0) {
        CachedCoverImage({
          coverArtId: this.album.coverArt,
          onImageReady: (): void => BarToneSampler.request(this.toneTabIndex)
        })
      } else {
        Column() {
          Text('♪')
            .fontSize(30)
            .fontColor(UiTokens.COLOR_TEXT_TERTIARY)
        }
        .width('100%')
        .height('100%')
        .backgroundColor(UiTokens.COLOR_PLACEHOLDER_BG)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      }

      MoreMenuIconButton({
        useDarkOverlay: true,
        menuItems: [
          {
            value: '播放全部',
            action: (): void => {
              void this.onPlayAll(this.album);
            }
          },
          {
            value: '添加到播放列表',
            action: (): void => {
              void this.onAppend(this.album);
            }
          }
        ]
      })
      .margin(6)
    }
    .width('100%')
    .aspectRatio(1)
    .borderRadius(10)
    .clip(true)
  }

  build() {
    CardContainer() {
      Column({ space: 10 }) {
        this.buildAlbumCover()

        Column({ space: 4 }) {
          Text(this.album.title ?? this.album.name ?? '未知专辑')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
            .width('100%')
            .height(UiTokens.LIBRARY_CARD_TITLE_HEIGHT)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          Text(this.album.artist.length > 0 ? this.album.artist : '未知歌手')
            .fontSize(13)
            .fontColor(UiTokens.COLOR_MUSIC_ARTIST)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
    }
  }
}
