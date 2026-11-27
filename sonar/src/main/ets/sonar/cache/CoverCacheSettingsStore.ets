import { common } from '@kit.AbilityKit';
import { CoverCacheStore } from './CoverCacheStore';
import { CacheSettingsPreferences, CacheSettingsPublishHooks } from './CacheSettingsPreferences';
import { AutoCacheMode, CacheLimitGb } from './SongCacheTypes';

class CoverCachePublishHooks implements CacheSettingsPublishHooks {
  publishLimitGb(limitGb: CacheLimitGb): void {
    CoverCacheStore.publishLimitGb(limitGb);
  }

  publishAutoCacheMode(mode: AutoCacheMode): void {
    CoverCacheStore.publishAutoCacheMode(mode);
  }
}

export class CoverCacheSettingsStore {
  private static instance: CoverCacheSettingsStore | null = null;
  private readonly prefs: CacheSettingsPreferences;

  private constructor() {
    this.prefs = new CacheSettingsPreferences(
      'sonar_cover_cache',
      'CoverCacheSettingsStore',
      new CoverCachePublishHooks()
    );
  }

  static getInstance(): CoverCacheSettingsStore {
    if (CoverCacheSettingsStore.instance === null) {
      CoverCacheSettingsStore.instance = new CoverCacheSettingsStore();
    }
    return CoverCacheSettingsStore.instance;
  }

  init(context: common.UIAbilityContext): Promise<boolean> {
    return this.prefs.init(context);
  }

  getAutoCacheMode(): AutoCacheMode {
    return this.prefs.getAutoCacheMode();
  }

  getLimitBytes(): number {
    return this.prefs.getLimitBytes();
  }

  async setAutoCacheMode(mode: AutoCacheMode): Promise<void> {
    await this.prefs.setAutoCacheMode(mode);
  }

  setLimitGb(limitGb: CacheLimitGb): Promise<boolean> {
    return this.prefs.setLimitGb(limitGb);
  }
}
