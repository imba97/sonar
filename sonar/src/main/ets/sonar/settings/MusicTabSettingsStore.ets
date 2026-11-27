import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { MusicListKind } from '../api/SubsonicTypes';
import { Logger } from '../common/Logger';

const STORE_NAME: string = 'sonar_music_tab';
const KEY_MUSIC_LIST_KIND: string = 'music_list_kind';
const DEFAULT_KIND: MusicListKind = 'random';

export class MusicTabSettingsStore {
  private static instance: MusicTabSettingsStore | null = null;
  private store: preferences.Preferences | null = null;
  private context: common.UIAbilityContext | null = null;
  private kind: MusicListKind = DEFAULT_KIND;
  private selectionMade: boolean = false;
  private loading: Promise<void> | null = null;
  private pendingWrite: Promise<void> = Promise.resolve();

  private constructor() {
  }

  static getInstance(): MusicTabSettingsStore {
    if (MusicTabSettingsStore.instance === null) {
      MusicTabSettingsStore.instance = new MusicTabSettingsStore();
    }
    return MusicTabSettingsStore.instance;
  }

  async init(context: common.UIAbilityContext): Promise<void> {
    this.context = context;
    await this.ensureReady();
  }

  async ensureReady(): Promise<void> {
    if (this.store !== null || this.context === null) {
      return;
    }
    if (this.loading !== null) {
      await this.loading;
      return;
    }
    this.loading = this.open(this.context);
    try {
      await this.loading;
    } finally {
      this.loading = null;
    }
  }

  private async open(context: common.UIAbilityContext): Promise<void> {
    try {
      const store: preferences.Preferences = await preferences.getPreferences(context, { name: STORE_NAME });
      const raw: string = (await store.get(KEY_MUSIC_LIST_KIND, DEFAULT_KIND)) as string;
      if (!this.selectionMade) {
        this.kind = MusicTabSettingsStore.normalizeKind(raw);
      }
      this.store = store;
    } catch (err) {
      Logger.warn('MusicTabSettingsStore', `init failed: ${(err as Error).message}`);
    }
  }

  getKind(): MusicListKind {
    return this.kind;
  }

  async setKind(kind: MusicListKind): Promise<void> {
    this.selectionMade = true;
    this.kind = kind;
    this.pendingWrite = this.pendingWrite.then(async (): Promise<void> => {
      await this.ensureReady();
      if (this.store === null || this.kind !== kind) {
        return;
      }
      try {
        await this.store.put(KEY_MUSIC_LIST_KIND, kind);
        await this.store.flush();
      } catch (err) {
        Logger.warn('MusicTabSettingsStore', `setKind failed: ${(err as Error).message}`);
      }
    });
    await this.pendingWrite;
  }

  private static normalizeKind(raw: string): MusicListKind {
    if (raw === 'random' || raw === 'frequent' || raw === 'recent' || raw === 'newest') {
      return raw;
    }
    return DEFAULT_KIND;
  }
}
