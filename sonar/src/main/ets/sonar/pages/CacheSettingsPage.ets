import { common } from '@kit.AbilityKit';
import { AuthPhase } from '../auth/AuthSession';
import { CoverCacheSettingsStore } from '../cache/CoverCacheSettingsStore';
import { SongCache } from '../cache/SongCache';
import { SongCacheSettingsStore } from '../cache/SongCacheSettingsStore';
import { AutoCacheMode, CacheLimitGb } from '../cache/SongCacheTypes';
import { CacheSettingsLoadState, CacheSettingsSection } from '../components/settings/CacheSettingsSection';
import { SongDownloadSection } from '../components/settings/SongDownloadSection';
import { CoverCache } from '../playback/CoverCache';
import { UiTokens } from '../ui/tokens/UiTokens';

@Component
export struct CacheSettingsPage {
  @StorageProp('authPhase') private authPhase: AuthPhase = 'booting';
  @StorageProp('songCacheUsedBytes') private songCacheUsedBytes: number = 0;
  @StorageProp('songCacheOfflineBytes') private songCacheOfflineBytes: number = 0;
  @StorageProp('songCacheLimitGb') private songCacheLimitGb: CacheLimitGb = 2;
  @StorageProp('songCacheAutoMode') private songCacheAutoMode: AutoCacheMode = 'wifi_only';
  @StorageProp('coverCacheUsedBytes') private coverCacheUsedBytes: number = 0;
  @StorageProp('coverCacheLimitGb') private coverCacheLimitGb: CacheLimitGb = 2;
  @StorageProp('coverCacheAutoMode') private coverCacheAutoMode: AutoCacheMode = 'wifi_only';
  @State private songLoadState: CacheSettingsLoadState = 'loading';
  @State private coverLoadState: CacheSettingsLoadState = 'loading';

  aboutToAppear(): void {
    void this.loadSongSettings();
    void this.loadCoverSettings();
  }

  private async loadSongSettings(): Promise<void> {
    this.songLoadState = 'loading';
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const ready: boolean = await SongCacheSettingsStore.getInstance().init(context);
    this.songLoadState = ready ? 'ready' : 'error';
  }

  private async loadCoverSettings(): Promise<void> {
    this.coverLoadState = 'loading';
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const ready: boolean = await CoverCacheSettingsStore.getInstance().init(context);
    this.coverLoadState = ready ? 'ready' : 'error';
  }

  private async saveSongLimit(limit: CacheLimitGb): Promise<void> {
    if (await SongCacheSettingsStore.getInstance().setLimitGb(limit)) {
      await SongCache.evictIfNeeded();
    }
  }

  private async saveCoverLimit(limit: CacheLimitGb): Promise<void> {
    if (await CoverCacheSettingsStore.getInstance().setLimitGb(limit)) {
      await CoverCache.evictIfNeeded();
    }
  }

  build() {
    Column({ space: UiTokens.SECTION_GAP }) {
      if (this.authPhase === 'authenticated') {
        SongDownloadSection()
      }

      CacheSettingsSection({
        title: '音乐缓存',
        modeTitle: '边听边下',
        modeDescription: '听歌时自动缓存到本地',
        mode: this.songCacheAutoMode,
        limitGb: this.songCacheLimitGb,
        usedBytes: this.songCacheUsedBytes,
        offlineBytes: this.songCacheOfflineBytes,
        showUsage: this.authPhase === 'authenticated',
        loadState: this.songLoadState,
        onRetryLoad: (): void => { void this.loadSongSettings(); },
        onSaveMode: (mode: AutoCacheMode): Promise<void> => SongCacheSettingsStore.getInstance().setAutoCacheMode(mode),
        onSaveLimit: (limit: CacheLimitGb): Promise<void> => this.saveSongLimit(limit)
      })

      CacheSettingsSection({
        title: '专辑图片缓存',
        modeTitle: '缓存图片',
        modeDescription: '浏览曲库与专辑时自动缓存封面',
        mode: this.coverCacheAutoMode,
        limitGb: this.coverCacheLimitGb,
        usedBytes: this.coverCacheUsedBytes,
        showUsage: this.authPhase === 'authenticated',
        loadState: this.coverLoadState,
        onRetryLoad: (): void => { void this.loadCoverSettings(); },
        onSaveMode: (mode: AutoCacheMode): Promise<void> => CoverCacheSettingsStore.getInstance().setAutoCacheMode(mode),
        onSaveLimit: (limit: CacheLimitGb): Promise<void> => this.saveCoverLimit(limit)
      })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
