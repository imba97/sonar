import { Song } from '../../api/SubsonicTypes';
import { CoverDisplayResolver } from '../../cache/CoverDisplayResolver';
import { SongCache } from '../../cache/SongCache';
import { SongDownloadRequest } from '../../cache/SongCacheTypes';
import { ToastUtil } from '../../common/ToastUtil';
import { PlaybackService } from '../../playback/PlaybackService';
import { PlaybackPhase } from '../../playback/PlaybackSnapshot';
import { UiTokens } from '../../ui/tokens/UiTokens';
import { MoreMenuIconButton } from '../buttons/MoreMenuIconButton';
import { TagButtonMenuItem } from '../buttons/TagButton';
import { EMPTY_SONG, formatTrackDuration, SongListTitle } from './SongListText';

const MUSIC_LIST_COVER_SIZE: number = 44;
const MUSIC_LIST_COVER_RADIUS: number = 8;

@Component
struct MusicListCoverThumb {
  @Prop coverArtId: string = '';
  @StorageProp('coverCacheRevision') private coverCacheRevision: number = 0;

  private coverUrl(_revision: number): string {
    return CoverDisplayResolver.resolve(this.coverArtId, 120) ?? '';
  }

  build() {
    if (this.coverArtId.length === 0) {
      Column() {
        Text('♪')
          .fontSize(18)
          .fontColor(UiTokens.COLOR_TEXT_TERTIARY)
      }
      .width(MUSIC_LIST_COVER_SIZE)
      .height(MUSIC_LIST_COVER_SIZE)
      .borderRadius(MUSIC_LIST_COVER_RADIUS)
      .backgroundColor(UiTokens.COLOR_CARD_BORDER)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .flexShrink(0)
      .margin({ right: 12 })
    } else {
      Image(this.coverUrl(this.coverCacheRevision))
        .width(MUSIC_LIST_COVER_SIZE)
        .height(MUSIC_LIST_COVER_SIZE)
        .borderRadius(MUSIC_LIST_COVER_RADIUS)
        .objectFit(ImageFit.Cover)
        .flexShrink(0)
        .margin({ right: 12 })
        .onVisibleAreaChange([0.0, 1.0], (visible: boolean, ratio: number) => {
          if (visible && ratio >= 1.0) {
            CoverDisplayResolver.enqueueWhenVisible(this.coverArtId);
          }
        })
    }
  }
}

@Component
export struct BrowseSongRow {
  @Prop song: Song = EMPTY_SONG;
  @Prop showArtist: boolean = false;
  @Prop showCover: boolean = false;
  @Prop coverArtId: string = '';
  @Prop showRemoveFromRecent: boolean = false;
  @StorageProp('playbackTrackId') private playbackTrackId: string = '';
  @StorageProp('playbackPhase') private playbackPhase: PlaybackPhase = 'idle';
  onPlay: () => void = () => {};
  onRemoveFromRecent: (songId: string) => void = (_songId: string) => {};

  private isHighlighted(): boolean {
    return this.playbackTrackId.length > 0 && this.playbackTrackId === this.song.id;
  }

  private trailingMetaText(): string {
    return this.isHighlighted() && this.playbackPhase === 'playing' ?
      '正在播放' : formatTrackDuration(this.song.duration);
  }

  private showToast(message: string): void {
    ToastUtil.show(this, message, 1600);
  }

  private menuItemsFor(song: Song): TagButtonMenuItem[] {
    const items: TagButtonMenuItem[] = [
      {
        value: '下一首播放',
        action: (): void => {
          void PlaybackService.enqueueNext(song);
          this.showToast(`已加入下一首：${song.title}`);
        }
      },
      {
        value: '添加到播放列表',
        action: (): void => {
          void this.appendSongToPlaylist(song);
        }
      },
      {
        value: '下载',
        action: (): void => { void this.requestDownload(song); }
      },
      {
        value: '详情',
        action: (): void => {
          this.showToast(`跳转音乐详情：${song.title}`);
        }
      }
    ];
    if (this.showRemoveFromRecent) {
      items.push({
        value: '移除',
        action: (): void => {
          this.onRemoveFromRecent(song.id);
          this.showToast(`已从最近播放移除：${song.title}`);
        }
      });
    }
    return items;
  }

  private async appendSongToPlaylist(song: Song): Promise<void> {
    const added: number = await PlaybackService.appendToPlaylist([song]);
    if (added > 0) {
      this.showToast(`已添加到播放列表：${song.title}`);
    } else {
      this.showToast(`已在播放列表中：${song.title}`);
    }
  }

  private async requestDownload(song: Song): Promise<void> {
    const context: UIContext = this.getUIContext();
    const request: SongDownloadRequest = SongCache.requestDownload(song.id);
    switch (request.state) {
      case 'cached':
        ToastUtil.showInContext(context, `已在缓存中：${song.title}`);
        return;
      case 'inProgress':
        ToastUtil.showInContext(context, `已在下载队列中：${song.title}`);
        return;
      case 'unavailable':
        ToastUtil.showInContext(context, '暂时无法下载，请稍后重试');
        return;
      case 'queued':
        ToastUtil.showInContext(context, `已加入下载：${song.title}`);
        break;
    }
    const outcome = await request.completion;
    if (outcome === 'completed') {
      ToastUtil.showInContext(context, `下载完成：${song.title}`);
    } else if (outcome === 'failed') {
      ToastUtil.showInContext(context, `下载失败，可在菜单重试：${song.title}`);
    } else if (outcome === 'cacheFull') {
      ToastUtil.showInContext(context, `缓存空间不足：${song.title}`);
    }
  }

  build() {
    Row() {
      if (this.showCover) {
        MusicListCoverThumb({ coverArtId: this.coverArtId })
      }
      SongListTitle({
        title: this.song.title,
        artist: this.showArtist ? (this.song.artist || '未知歌手') : '',
        highlighted: this.isHighlighted()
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
        .margin({ right: 4 })

      MoreMenuIconButton({ menuItems: this.menuItemsFor(this.song) })
        .flexShrink(0)
    }
    .width('100%')
    .padding({ top: 14, bottom: 14 })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.onPlay();
    })
  }
}
