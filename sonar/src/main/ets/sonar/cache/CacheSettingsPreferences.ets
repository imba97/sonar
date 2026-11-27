import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { Logger } from '../common/Logger';
import { CacheAutoModeUtil } from './CacheAutoModeUtil';
import { AutoCacheMode, CacheLimitGb } from './SongCacheTypes';

const MODE_KEY: string = 'auto_cache_mode';
const LIMIT_KEY: string = 'limit_gb';

export interface CacheSettingsPublishHooks {
  publishLimitGb(limitGb: CacheLimitGb): void;
  publishAutoCacheMode(mode: AutoCacheMode): void;
}

/** Preferences 读写 + 规范化，音乐/封面缓存设置 Store 共用 */
export class CacheSettingsPreferences {
  private store: preferences.Preferences | null = null;
  private context: common.UIAbilityContext | null = null;
  private loadTask: Promise<boolean> | null = null;
  private writes: Promise<void> = Promise.resolve();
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

  init(context: common.UIAbilityContext): Promise<boolean> {
    this.context = context;
    return this.ensureReady();
  }

  private async ensureReady(): Promise<boolean> {
    if (this.store !== null) {
      return true;
    }
    if (this.loadTask !== null) {
      return await this.loadTask;
    }
    if (this.context === null) {
      return false;
    }
    this.loadTask = this.open(this.context);
    try {
      return await this.loadTask;
    } finally {
      this.loadTask = null;
    }
  }

  private async open(context: common.UIAbilityContext): Promise<boolean> {
    try {
      const store: preferences.Preferences = await preferences.getPreferences(context, { name: this.storeName });
      const mode: string = (await store.get(MODE_KEY, 'wifi_only')) as string;
      const limit: number = (await store.get(LIMIT_KEY, 2)) as number;
      this.autoCacheMode = CacheAutoModeUtil.normalizeMode(mode);
      this.limitGb = CacheAutoModeUtil.normalizeLimitGb(limit);
      this.hooks.publishLimitGb(this.limitGb);
      this.hooks.publishAutoCacheMode(this.autoCacheMode);
      this.store = store;
      return true;
    } catch (err) {
      Logger.warn(this.logTag, `init failed: ${(err as Error).message}`);
      return false;
    }
  }

  getAutoCacheMode(): AutoCacheMode {
    return this.autoCacheMode;
  }

  getLimitBytes(): number {
    return this.limitGb * 1024 * 1024 * 1024;
  }

  setAutoCacheMode(mode: AutoCacheMode): Promise<boolean> {
    return this.update(mode, undefined);
  }

  setLimitGb(limitGb: CacheLimitGb): Promise<boolean> {
    return this.update(undefined, limitGb);
  }

  private update(mode: AutoCacheMode | undefined, limitGb: CacheLimitGb | undefined): Promise<boolean> {
    const write: Promise<boolean> = this.writes.then(async (): Promise<boolean> => {
      await this.ensureReady();
      const store: preferences.Preferences | null = this.store;
      if (store === null) {
        throw new Error('Cache settings are unavailable');
      }
      const nextMode: AutoCacheMode = mode ?? this.autoCacheMode;
      const nextLimit: CacheLimitGb = limitGb ?? this.limitGb;
      const modeChanged: boolean = nextMode !== this.autoCacheMode;
      const limitChanged: boolean = nextLimit !== this.limitGb;
      if (!modeChanged && !limitChanged) {
        return false;
      }
      // A failed flush can leave values staged in Preferences. Replace both from the last committed settings.
      await store.put(MODE_KEY, nextMode);
      await store.put(LIMIT_KEY, nextLimit);
      await store.flush();
      this.autoCacheMode = nextMode;
      this.limitGb = nextLimit;
      if (modeChanged) {
        this.hooks.publishAutoCacheMode(nextMode);
      }
      if (limitChanged) {
        this.hooks.publishLimitGb(nextLimit);
      }
      return true;
    });
    this.writes = write.then((): void => {}, (err: Error): void => {
      Logger.warn(this.logTag, `save failed: ${err.message}`);
    });
    return write;
  }
}
