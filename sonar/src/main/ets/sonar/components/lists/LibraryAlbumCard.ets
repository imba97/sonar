import { Album } from '../../api/SubsonicTypes';
import { CoverDisplayResolver } from '../../cache/CoverDisplayResolver';
import { CardContainer } from '../layout/CardContainer';
import { AutoMarqueeText } from '../layout/AutoMarqueeText';
import { UiTokens } from '../../ui/tokens/UiTokens';

@Component
export struct LibraryAlbumCard {
  @Prop album: Album = { id: '', artist: '', artistId: '' };
  @StorageProp('coverCacheRevision') private coverCacheRevision: number = 0;
  onPlayAll: (album: Album) => void = (_album: Album) => {};
  onAppend: (album: Album) => void = (_album: Album) => {};

  private coverUrl(_revision: number): string | undefined {
    return CoverDisplayResolver.resolve(this.album.coverArt, 300);
  }

  @Builder
  private buildAlbumCover() {
    Stack({ alignContent: Alignment.TopEnd }) {
      if (this.album.coverArt !== undefined && this.album.coverArt.length > 0) {
        Image(this.coverUrl(this.coverCacheRevision))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .alt('#E5E5EA')
          .onVisibleAreaChange([0.0, 1.0], (visible: boolean, ratio: number) => {
            if (visible && ratio >= 1.0) {
              CoverDisplayResolver.enqueueWhenVisible(this.album.coverArt);
            }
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

      Button({ type: ButtonType.Circle, stateEffect: true }) {
        Image($r('app.media.ic_more_vert'))
          .width(20)
          .height(20)
          .objectFit(ImageFit.Contain)
      }
      .width(32)
      .height(32)
      .backgroundColor('#66000000')
      .margin(6)
      .hitTestBehavior(HitTestMode.Block)
      .accessibilityText('更多操作')
      .responseRegion({ width: 40, height: 40 })
      .bindMenu([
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
      ])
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
          AutoMarqueeText({
            text: this.album.title ?? this.album.name ?? '未知专辑',
            fontSize: 15,
            fontWeight: FontWeight.Medium,
            fontColor: UiTokens.COLOR_TEXT_PRIMARY
          })
            .width('100%')
            .height(UiTokens.LIBRARY_CARD_TITLE_HEIGHT)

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
