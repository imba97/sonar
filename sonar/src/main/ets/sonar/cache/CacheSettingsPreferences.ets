import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { Logger } from '../common/Logger';
import { CacheAutoModeUtil } from './CacheAutoModeUtil';
import { AutoCacheMode, CacheLimitGb } from './SongCacheTypes';

export interface CacheSettingsPublishHooks {
  publishLimitGb(limitGb: CacheLimitGb): void;
  publishAutoCacheMode(mode: AutoCacheMode): void;
}

/** Preferences 读写 + 规范化，音乐/封面缓存设置 Store 共用 */
export class CacheSettingsPreferences {
  private store: preferences.Preferences | null = null;
  private context: common.UIAbilityContext | null = null;
  private loadTask: Promise<void> | null = null;
  private autoCacheMode: AutoCacheMode = 'wifi_only';
  private limitGb: CacheLimitGb = 2;
  private readonly storeName: string;
  private readonly logTag: string;
  private readonly hooks: CacheSettingsPublishHooks;

  constructor(storeName: string, logTag: string, hooks: CacheSettingsPublishHooks) {
    this.storeName = storeName;
    this.logTag = logTag;
    this.hooks = hooks;
  }

  async init(context: common.UIAbilityContext): Promise<void> {
    this.context = context;
    await this.ensureReady();
  }

  async ensureReady(): Promise<void> {
    if (this.store !== null || this.context === null) {
      return;
    }
    if (this.loadTask !== null) {
      await this.loadTask;
      return;
    }
    this.loadTask = this.open(this.context);
    try {
      await this.loadTask;
    } finally {
      this.loadTask = null;
    }
  }

  private async open(context: common.UIAbilityContext): Promise<void> {
    try {
      const store: preferences.Preferences = await preferences.getPreferences(context, { name: this.storeName });
      const mode: string = (await store.get('auto_cache_mode', 'wifi_only')) as string;
      const limit: number = (await store.get('limit_gb', 2)) as number;
      this.autoCacheMode = CacheAutoModeUtil.normalizeMode(mode);
      this.limitGb = CacheAutoModeUtil.normalizeLimitGb(limit);
      this.store = store;
      this.hooks.publishLimitGb(this.limitGb);
      this.hooks.publishAutoCacheMode(this.autoCacheMode);
    } catch (err) {
      Logger.warn(this.logTag, `init failed: ${(err as Error).message}`);
    }
  }

  getAutoCacheMode(): AutoCacheMode {
    return this.autoCacheMode;
  }

  getLimitGb(): CacheLimitGb {
    return this.limitGb;
  }

  getLimitBytes(): number {
    return this.limitGb * 1024 * 1024 * 1024;
  }

  async setAutoCacheMode(mode: AutoCacheMode): Promise<void> {
    await this.ensureReady();
    if (this.store === null) {
      return;
    }
    this.autoCacheMode = mode;
    try {
      await this.store.put('auto_cache_mode', mode);
      await this.store.flush();
    } catch (err) {
      Logger.warn(this.logTag, `setAutoCacheMode failed: ${(err as Error).message}`);
      return;
    }
    this.hooks.publishAutoCacheMode(mode);
  }

  async setLimitGb(limitGb: CacheLimitGb): Promise<void> {
    await this.ensureReady();
    if (this.store === null) {
      return;
    }
    this.limitGb = limitGb;
    try {
      await this.store.put('limit_gb', limitGb);
      await this.store.flush();
    } catch (err) {
      Logger.warn(this.logTag, `setLimitGb failed: ${(err as Error).message}`);
      return;
    }
    this.hooks.publishLimitGb(limitGb);
  }
}
