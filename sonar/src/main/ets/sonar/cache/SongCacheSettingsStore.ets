import { common } from '@kit.AbilityKit';
import { SongCacheStore } from './SongCacheStore';
import { CacheSettingsPreferences, CacheSettingsPublishHooks } from './CacheSettingsPreferences';
import { AutoCacheMode, CacheLimitGb } from './SongCacheTypes';

class SongCachePublishHooks implements CacheSettingsPublishHooks {
  publishLimitGb(limitGb: CacheLimitGb): void {
    SongCacheStore.publishLimitGb(limitGb);
  }

  publishAutoCacheMode(mode: AutoCacheMode): void {
    SongCacheStore.publishAutoCacheMode(mode);
  }
}

export class SongCacheSettingsStore {
  private static instance: SongCacheSettingsStore | null = null;
  private readonly prefs: CacheSettingsPreferences;
  private readonly modeListeners: Set<() => void> = new Set();

  private constructor() {
    this.prefs = new CacheSettingsPreferences(
      'sonar_song_cache',
      'SongCacheSettingsStore',
      new SongCachePublishHooks()
    );
  }

  static getInstance(): SongCacheSettingsStore {
    if (SongCacheSettingsStore.instance === null) {
      SongCacheSettingsStore.instance = new SongCacheSettingsStore();
    }
    return SongCacheSettingsStore.instance;
  }

  async init(context: common.UIAbilityContext): Promise<void> {
    await this.prefs.init(context);
  }

  async ensureReady(): Promise<void> {
    await this.prefs.ensureReady();
  }

  getAutoCacheMode(): AutoCacheMode {
    return this.prefs.getAutoCacheMode();
  }

  subscribeAutoCacheMode(listener: () => void): () => void {
    this.modeListeners.add(listener);
    return (): void => { this.modeListeners.delete(listener); };
  }

  getLimitGb(): CacheLimitGb {
    return this.prefs.getLimitGb();
  }

  getLimitBytes(): number {
    return this.prefs.getLimitBytes();
  }

  async setAutoCacheMode(mode: AutoCacheMode): Promise<void> {
    if (await this.prefs.setAutoCacheMode(mode)) {
      for (const listener of this.modeListeners) {
        listener();
      }
    }
  }

  setLimitGb(limitGb: CacheLimitGb): Promise<boolean> {
    return this.prefs.setLimitGb(limitGb);
  }
}
