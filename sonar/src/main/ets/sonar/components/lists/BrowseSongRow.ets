import { Song, SongDetailRouteParam } from '../../api/SubsonicTypes';
import { AuthPhase } from '../../auth/AuthSession';
import { AuthStore, SavedAuth } from '../../auth/AuthStore';
import { SongCache } from '../../cache/SongCache';
import { SongCacheStore } from '../../cache/SongCacheStore';
import { SongCacheStatus, SongDownloadRequest } from '../../cache/SongCacheTypes';
import { ToastUtil } from '../../common/ToastUtil';
import { PlaybackService } from '../../playback/PlaybackService';
import { PlaybackPhase } from '../../playback/PlaybackSnapshot';
import { EnqueueNextResult, PlaylistAppendResult } from '../../playback/PlaylistResults';
import { BarToneSampler } from '../../ui/color/BarToneSampler';
import { UiTokens } from '../../ui/tokens/UiTokens';
import { MoreMenuIconButton } from '../buttons/MoreMenuIconButton';
import { TagButtonMenuItem } from '../buttons/TagButton';
import { PLAYLIST_UNAVAILABLE, playlistAppendMessage } from '../playlist/PlaylistMessages';
import { CachedCoverImage } from './CachedCoverImage';
import { EMPTY_SONG, formatTrackDuration, SongListTitle } from './SongListText';

const MUSIC_LIST_COVER_SIZE: number = 44;
const MUSIC_LIST_COVER_RADIUS: number = 8;

@Component
struct MusicListCoverThumb {
  @Prop coverArtId: string = '';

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
      CachedCoverImage({
        coverArtId: this.coverArtId,
        displaySize: 120,
        tileSize: MUSIC_LIST_COVER_SIZE,
        radius: MUSIC_LIST_COVER_RADIUS,
        onImageReady: (): void => BarToneSampler.request(0)
      })
        .flexShrink(0)
        .margin({ right: 12 })
    }
  }
}

@Component
export struct BrowseSongRow {
  @Consume('appPathStack') appPathStack: NavPathStack;
  @Prop @Watch('bindCacheStatus') song: Song = EMPTY_SONG;
  @Prop showArtist: boolean = false;
  @Prop showCover: boolean = false;
  @Prop coverArtId: string = '';
  @Prop showRemoveFromRecent: boolean = false;
  @StorageProp('authPhase') private authPhase: AuthPhase = 'booting';
  @StorageProp('playbackTrackId') private playbackTrackId: string = '';
  @StorageProp('playbackPhase') private playbackPhase: PlaybackPhase = 'idle';
  @State private cacheStatus: SongCacheStatus = 'none';
  onPlay: () => void = () => {};
  onRemoveFromRecent: (song: Song) => void = (_song: Song) => {};
  private subscribedSongId: string = '';
  private unsubscribeCache: (() => void) | null = null;

  aboutToAppear(): void {
    this.bindCacheStatus();
  }

  aboutToDisappear(): void {
    this.unsubscribeCache?.();
    this.unsubscribeCache = null;
    this.subscribedSongId = '';
  }

  private bindCacheStatus(): void {
    const id: string = this.song.id;
    if (id === this.subscribedSongId) {
      return;
    }
    this.unsubscribeCache?.();
    this.unsubscribeCache = null;
    this.subscribedSongId = id;
    this.cacheStatus = SongCache.getStatus(id);
    if (id.length > 0) {
      this.unsubscribeCache = SongCacheStore.subscribeSong(id, (): void => {
        if (this.subscribedSongId === id) {
          this.cacheStatus = SongCache.getStatus(id);
        }
      });
    }
  }

  private isHighlighted(): boolean {
    return this.playbackTrackId.length > 0 && this.playbackTrackId === this.song.id;
  }

  private trailingMetaText(): string {
    return this.isHighlighted() && this.playbackPhase === 'playing' ?
      '正在播放' : formatTrackDuration(this.song.duration);
  }

  private cacheStatusLabel(): string {
    switch (this.cacheStatus) {
      case 'queued': return '排队中';
      case 'downloading': return '下载中';
      case 'cached': return '可离线';
      default: return '';
    }
  }

  private showToast(message: string): void {
    ToastUtil.show(this, message, 1600);
  }

  private menuItemsFor(song: Song): TagButtonMenuItem[] {
    const owner: SavedAuth | null = this.authPhase === 'authenticated' ? AuthStore.getInstance().getCredentials() : null;
    const canCancel: boolean = this.cacheStatus === 'queued' || this.cacheStatus === 'downloading';
    const items: TagButtonMenuItem[] = [
      {
        value: '下一首播放',
        action: (): void => {
          void this.enqueueSongNext(song);
        }
      },
      {
        value: '添加到播放列表',
        action: (): void => {
          void this.appendSongToPlaylist(song);
        }
      },
      {
        value: canCancel ? '取消下载' : this.cacheStatus === 'cached' ? '可离线' : '下载到本地',
        enabled: owner !== null && this.cacheStatus !== 'cached',
        action: (): void => {
          if (owner === null || owner !== AuthStore.getInstance().getCredentials()) {
            return;
          }
          if (canCancel) {
            if (SongCache.cancelManualDownload(song.id)) {
              this.showToast(`已取消下载：${song.title}`);
            }
          } else {
            void this.requestDownload(song, owner);
          }
        }
      },
      {
        value: '详情',
        action: (): void => {
          this.openDetails(song);
        }
      }
    ];
    if (this.showRemoveFromRecent) {
      items.push({
        value: '移除',
        action: (): void => {
          if (owner !== null && owner === AuthStore.getInstance().getCredentials()) {
            this.onRemoveFromRecent(song);
          }
        }
      });
    }
    return items;
  }

  private openDetails(song: Song): void {
    const owner: SavedAuth | null = AuthStore.getInstance().getCredentials();
    if (owner === null || song.id.length === 0) {
      return;
    }
    const route: SongDetailRouteParam = {
      song,
      coverArtId: song.coverArt || this.coverArtId,
      ownerServer: owner.remoteServerUrl,
      ownerUsername: owner.username
    };
    this.appPathStack.pushPathByName('SongDetailPage', route);
  }

  private async enqueueSongNext(song: Song): Promise<void> {
    try {
      const result: EnqueueNextResult = await PlaybackService.enqueueNext(song, this.coverArtId);
      if (result === 'queued') {
        this.showToast(`已加入下一首：${song.title}`);
      } else if (result === 'unavailable') {
        this.showToast(PLAYLIST_UNAVAILABLE);
      }
    } catch (_err) {
      this.showToast('安排下一首失败，请重试');
    }
  }

  private async appendSongToPlaylist(song: Song): Promise<void> {
    try {
      const result: PlaylistAppendResult = await PlaybackService.appendToPlaylist([song], this.coverArtId);
      this.showToast(playlistAppendMessage(result, song.title));
    } catch (_err) {
      this.showToast('添加到播放列表失败，请重试');
    }
  }

  private async requestDownload(song: Song, owner: SavedAuth): Promise<void> {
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
    if (owner !== AuthStore.getInstance().getCredentials()) {
      return;
    }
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

      Column({ space: 2 }) {
        Text(this.trailingMetaText())
          .fontSize(11)
          .fontColor(UiTokens.COLOR_TEXT_TERTIARY)
          .maxLines(1)
        if (this.cacheStatus !== 'none') {
          Text(this.cacheStatusLabel())
            .fontSize(11)
            .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
            .maxLines(1)
        }
      }
      .alignItems(HorizontalAlign.End)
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
