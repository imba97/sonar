import { Song, SongDetailRouteParam } from '../api/SubsonicTypes';
import { AuthPhase } from '../auth/AuthSession';
import { AuthStore, SavedAuth } from '../auth/AuthStore';
import { SongCacheStore } from '../cache/SongCacheStore';
import { SongCacheStatus } from '../cache/SongCacheTypes';
import { CardContainer } from '../components/layout/CardContainer';
import { CachedCoverImage } from '../components/lists/CachedCoverImage';
import {
  applySongCacheAction, observeSongCacheStatus, removeSongDownload, songCacheActionLabel, songCacheStatusLabel
} from '../components/lists/SongCacheActions';
import { EMPTY_SONG, formatTrackDuration } from '../components/lists/SongListText';
import { SecondaryHdsDestination } from '../components/navigation/SecondaryHdsDestination';
import { UiTokens } from '../ui/tokens/UiTokens';

const COVER_SIZE: number = 144;

interface SongDetailField {
  label: string;
  value: string;
}

@Component
export struct SongDetailPage {
  @StorageProp('authPhase') @Watch('bindCacheStatus') private authPhase: AuthPhase = 'booting';
  @State @Watch('bindCacheStatus') private route: SongDetailRouteParam | null = null;
  @State private cacheStatus: SongCacheStatus = 'none';
  @State private removingCache: boolean = false;
  private unsubscribeCache: (() => void) | null = null;

  aboutToAppear(): void {
    this.bindCacheStatus();
  }

  aboutToDisappear(): void {
    this.unsubscribeCache?.();
    this.unsubscribeCache = null;
  }

  private bindCacheStatus(): void {
    this.unsubscribeCache?.();
    const route: SongDetailRouteParam | null = this.route;
    if (route !== null && this.isCurrentRoute()) {
      this.unsubscribeCache = observeSongCacheStatus(route.song.id, (status: SongCacheStatus): void => {
        this.cacheStatus = status;
      });
    } else {
      this.unsubscribeCache = null;
      this.cacheStatus = 'none';
    }
  }

  private async handleCacheAction(removeCached: boolean = false): Promise<void> {
    if (!this.isCurrentRoute() || this.removingCache) {
      return;
    }
    const owner: SavedAuth | null = AuthStore.getInstance().getCredentials();
    const status: SongCacheStatus = this.cacheStatus;
    const removing: boolean = removeCached || status === 'saved';
    this.removingCache = removing;
    try {
      if (removeCached) {
        await removeSongDownload(this.getUIContext(), this.song(), owner);
      } else {
        await applySongCacheAction(this.getUIContext(), this.song(), owner, status);
      }
    } finally {
      if (removing) {
        this.removingCache = false;
      }
    }
  }

  private isCurrentRoute(): boolean {
    const route: SongDetailRouteParam | null = this.route;
    const owner: SavedAuth | null = AuthStore.getInstance().getCredentials();
    return this.authPhase === 'authenticated' && owner !== null && route !== null && !!route.song?.id &&
      route.ownerServer === owner.remoteServerUrl && route.ownerUsername === owner.username;
  }

  private song(): Song {
    return this.route?.song ?? EMPTY_SONG;
  }

  private detailFields(): SongDetailField[] {
    const song: Song = this.song();
    const suffix: string = song.suffix?.trim() ?? '';
    const fields: SongDetailField[] = [
      { label: '专辑', value: song.album?.trim() ?? '' },
      { label: '时长', value: song.duration > 0 ? formatTrackDuration(song.duration) : '' },
      { label: '格式', value: suffix.length > 0 ? suffix.toUpperCase() : song.contentType?.trim() ?? '' },
      { label: '比特率', value: (song.bitRate ?? 0) > 0 ? `${song.bitRate} kbps` : '' },
      { label: '文件大小', value: song.size > 0 ? SongCacheStore.formatBytes(song.size) : '' },
      { label: '年份', value: (song.year ?? 0) > 0 ? String(song.year) : '' },
      { label: '曲序', value: (song.track ?? 0) > 0 ? String(song.track) : '' },
      { label: '流派', value: song.genre?.trim() ?? '' }
    ];
    return fields.filter((field: SongDetailField): boolean => field.value.length > 0);
  }

  @LocalBuilder
  private buildCover() {
    if ((this.route?.coverArtId ?? '').length > 0) {
      CachedCoverImage({ coverArtId: this.route?.coverArtId ?? '', displaySize: 480, tileSize: COVER_SIZE, radius: 16 })
    } else {
      Stack() {
        Text('♪')
          .fontSize(44)
          .fontColor(UiTokens.COLOR_TEXT_TERTIARY)
          .accessibilityLevel('no')
      }
      .width(COVER_SIZE)
      .height(COVER_SIZE)
      .borderRadius(16)
      .backgroundColor(UiTokens.COLOR_PLACEHOLDER_BG)
    }
  }

  @LocalBuilder
  private buildSongHeader() {
    Column({ space: 8 }) {
      this.buildCover()
      Text(this.song().title || '未知曲目')
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
        .maxLines(3)
        .textAlign(TextAlign.Center)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .margin({ top: 6 })
      if ((this.song().artist?.trim() ?? '').length > 0) {
        Text(this.song().artist)
          .fontSize(14)
          .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
          .textAlign(TextAlign.Center)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
  }

  @LocalBuilder
  private buildOfflineCard() {
    CardContainer() {
      Row({ space: 12 }) {
        Column({ space: 4 }) {
          Text('离线缓存')
            .fontSize(14)
            .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
          Text(songCacheStatusLabel(this.cacheStatus))
            .fontSize(13)
            .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        if (this.cacheStatus !== 'saving') {
          Column() {
            Button(this.removingCache ? '处理中…' : songCacheActionLabel(this.cacheStatus))
              .constraintSize({ minHeight: 44 })
              .padding({ left: 14, right: 14 })
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
              .backgroundColor(UiTokens.COLOR_PRIMARY_SOFT_BG)
              .enabled(!this.removingCache)
              .onClick((): void => { void this.handleCacheAction(); })
            if (this.cacheStatus === 'cached') {
              Button('移除缓存')
                .constraintSize({ minHeight: 44 })
                .padding({ left: 14, right: 14 })
                .fontSize(14)
                .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
                .backgroundColor(Color.Transparent)
                .enabled(!this.removingCache)
                .onClick((): void => { void this.handleCacheAction(true); })
            }
          }
          .flexShrink(0)
        }
      }
      .width('100%')
      .constraintSize({ minHeight: 44 })
    }
  }

  @LocalBuilder
  private buildDetails() {
    CardContainer() {
      Column({ space: 12 }) {
        ForEach(this.detailFields(), (field: SongDetailField) => {
          Row({ space: 12 }) {
            Text(field.label)
              .fontSize(13)
              .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
              .flexShrink(0)
            Text(field.value)
              .fontSize(14)
              .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
              .layoutWeight(1)
              .textAlign(TextAlign.End)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .accessibilityGroup(true)
        }, (field: SongDetailField): string => field.label)
      }
      .width('100%')
    }
  }

  @LocalBuilder
  private buildContent() {
    if (this.isCurrentRoute()) {
      Column({ space: UiTokens.SECTION_GAP }) {
        this.buildSongHeader()
        this.buildOfflineCard()
        if (this.detailFields().length > 0) {
          this.buildDetails()
        }
      }
      .width('100%')
      .constraintSize({ maxWidth: 480 })
    } else {
      Text('歌曲详情不可用')
        .fontSize(14)
        .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
    }
  }

  build() {
    SecondaryHdsDestination({
      title: '歌曲详情',
      contentVariant: 'hero',
      content: this.buildContent,
      onDestinationReady: (context: NavDestinationContext): void => {
        this.route = (context.pathInfo.param as SongDetailRouteParam | undefined) ?? null;
      }
    })
  }
}
