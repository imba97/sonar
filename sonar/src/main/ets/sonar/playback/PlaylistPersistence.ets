import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { Song } from '../api/SubsonicTypes';
import { SubsonicClient } from '../api/SubsonicClient';
import { Logger } from '../common/Logger';

const STORE_NAME: string = 'sonar_playlist';
const KEY_SONGS_JSON: string = 'songs_json';
const KEY_CURRENT_INDEX: string = 'current_index';

// 与 SongMetadataCache.FETCH_CONCURRENCY 对齐：每批 6 首并发拉取。
const HYDRATE_CONCURRENCY: number = 6;
// 启动恢复路径总超时：单首失败不能让整组阻塞超过 5s。
const HYDRATE_TOTAL_TIMEOUT_MS: number = 5000;

// PersistedSong 是 Song 的可序列化子集：去掉 starred（无需恢复），
// 字段与 SubsonicTypes.Song 保持一致；如 Song 新增字段，需同步此处。
// 注：ArkTS 严格模式不支持 utility type (Pick/Omit/Partial)，因此展开写。
interface PersistedSong {
  id: string;
  parent: string;
  isDir: boolean;
  title: string;
  album: string;
  artist: string;
  track?: number;
  year?: number;
  genre?: string;
  coverArt?: string;
  albumId?: string;
  size: number;
  contentType?: string;
  suffix?: string;
  duration: number;
  bitRate?: number;
  path?: string;
  playCount?: number;
  created?: string;
}

export interface RestoredPlaylist {
  songs: Song[];
  currentIndex: number;
}

export class PlaylistPersistence {
  private static instance: PlaylistPersistence | null = null;
  private store: preferences.Preferences | null = null;
  private context: common.UIAbilityContext | null = null;
  private persistTimerId: number = -1;
  private pendingSongs: Song[] = [];
  private pendingIndex: number = -1;

  private constructor() {
  }

  static getInstance(): PlaylistPersistence {
    if (PlaylistPersistence.instance === null) {
      PlaylistPersistence.instance = new PlaylistPersistence();
    }
    return PlaylistPersistence.instance;
  }

  async init(context: common.UIAbilityContext): Promise<void> {
    this.context = context;
    if (this.store !== null) {
      return;
    }
    try {
      this.store = await preferences.getPreferences(context, { name: STORE_NAME });
    } catch (err) {
      Logger.warn('PlaylistPersistence', `init failed: ${(err as Error).message}`);
    }
  }

  async ensureReady(): Promise<void> {
    if (this.store !== null) {
      return;
    }
    if (this.context === null) {
      return;
    }
    await this.init(this.context);
  }

  scheduleSave(songs: Song[], currentIndex: number): void {
    this.pendingSongs = songs;
    this.pendingIndex = currentIndex;
    if (this.persistTimerId >= 0) {
      clearTimeout(this.persistTimerId);
    }
    this.persistTimerId = setTimeout(() => {
      this.persistTimerId = -1;
      void this.flushPending();
    }, 400);
  }

  async flushPending(): Promise<void> {
    await this.save(this.pendingSongs, this.pendingIndex);
  }

  async save(songs: Song[], currentIndex: number): Promise<void> {
    await this.ensureReady();
    if (this.store === null) {
      return;
    }
    try {
      const payload: PersistedSong[] = songs.map((song: Song) => PlaylistPersistence.toPersisted(song));
      await this.store.put(KEY_SONGS_JSON, JSON.stringify(payload));
      await this.store.put(KEY_CURRENT_INDEX, currentIndex);
      await this.store.flush();
    } catch (err) {
      Logger.warn('PlaylistPersistence', `save failed: ${(err as Error).message}`);
    }
  }

  async load(): Promise<RestoredPlaylist | null> {
    await this.ensureReady();
    if (this.store === null) {
      return null;
    }
    try {
      const rawJson: string = (await this.store.get(KEY_SONGS_JSON, '[]')) as string;
      const currentIndex: number = (await this.store.get(KEY_CURRENT_INDEX, -1)) as number;
      const parsed: PersistedSong[] = JSON.parse(rawJson) as PersistedSong[];
      if (!Array.isArray(parsed) || parsed.length === 0) {
        return null;
      }
      const songs: Song[] = await PlaylistPersistence.hydrateSongs(parsed);
      if (songs.length === 0) {
        return null;
      }
      let safeIndex: number = currentIndex;
      if (safeIndex < 0 || safeIndex >= songs.length) {
        safeIndex = 0;
      }
      return { songs: songs, currentIndex: safeIndex };
    } catch (err) {
      Logger.warn('PlaylistPersistence', `load failed: ${(err as Error).message}`);
      return null;
    }
  }

  async clear(): Promise<void> {
    await this.ensureReady();
    if (this.store === null) {
      return;
    }
    try {
      await this.store.delete(KEY_SONGS_JSON);
      await this.store.delete(KEY_CURRENT_INDEX);
      await this.store.flush();
    } catch (err) {
      Logger.warn('PlaylistPersistence', `clear failed: ${(err as Error).message}`);
    }
  }

  private static toPersisted(song: Song): PersistedSong {
    const persisted: PersistedSong = {
      id: song.id,
      parent: song.parent,
      isDir: song.isDir,
      title: song.title,
      album: song.album,
      artist: song.artist,
      size: song.size,
      duration: song.duration
    };
    if (song.track !== undefined) {
      persisted.track = song.track;
    }
    if (song.year !== undefined) {
      persisted.year = song.year;
    }
    if (song.genre !== undefined) {
      persisted.genre = song.genre;
    }
    if (song.coverArt !== undefined) {
      persisted.coverArt = song.coverArt;
    }
    if (song.albumId !== undefined) {
      persisted.albumId = song.albumId;
    }
    if (song.contentType !== undefined) {
      persisted.contentType = song.contentType;
    }
    if (song.suffix !== undefined) {
      persisted.suffix = song.suffix;
    }
    if (song.bitRate !== undefined) {
      persisted.bitRate = song.bitRate;
    }
    if (song.path !== undefined) {
      persisted.path = song.path;
    }
    if (song.playCount !== undefined) {
      persisted.playCount = song.playCount;
    }
    if (song.created !== undefined) {
      persisted.created = song.created;
    }
    return persisted;
  }

  private static fromPersisted(item: PersistedSong): Song {
    // 注意：当 hydrate 走 fallback 路径（server 不可达）时，starred 等可选字段会缺失。
    // 播放路径不会强依赖这些字段；若后续功能（如专辑页跳转）需要 albumId，
    // 可考虑 hydrate 完成后异步批量回填。
    const song: Song = {
      id: item.id,
      parent: item.parent,
      isDir: item.isDir,
      title: item.title,
      album: item.album,
      artist: item.artist,
      size: item.size,
      duration: item.duration
    };
    if (item.track !== undefined) {
      song.track = item.track;
    }
    if (item.year !== undefined) {
      song.year = item.year;
    }
    if (item.genre !== undefined) {
      song.genre = item.genre;
    }
    if (item.coverArt !== undefined) {
      song.coverArt = item.coverArt;
    }
    if (item.albumId !== undefined) {
      song.albumId = item.albumId;
    }
    if (item.contentType !== undefined) {
      song.contentType = item.contentType;
    }
    if (item.suffix !== undefined) {
      song.suffix = item.suffix;
    }
    if (item.bitRate !== undefined) {
      song.bitRate = item.bitRate;
    }
    if (item.path !== undefined) {
      song.path = item.path;
    }
    if (item.playCount !== undefined) {
      song.playCount = item.playCount;
    }
    if (item.created !== undefined) {
      song.created = item.created;
    }
    return song;
  }

  private static async hydrateSongs(stored: PersistedSong[]): Promise<Song[]> {
    const client: SubsonicClient = SubsonicClient.getInstance();
    // 预过滤空 id，避免对无效条目发起网络请求。
    const valid: PersistedSong[] = stored.filter((s: PersistedSong): boolean => s.id.length > 0);
    if (valid.length === 0) {
      return [];
    }
    const result: Song[] = new Array<Song>(valid.length);
    // 启动期路径：受 HYDRATE_TOTAL_TIMEOUT_MS 兜底，
    // 避免任何一首卡死导致 App 冷启动时间被拖到分钟级。
    const overallDeadlineMs: number = Date.now() + HYDRATE_TOTAL_TIMEOUT_MS;
    let timedOut: boolean = false;
    for (let start: number = 0; start < valid.length; start += HYDRATE_CONCURRENCY) {
      if (timedOut) {
        // 已超时：剩余条目退回到持久化的快照，按原顺序填入，不再发起网络。
        for (let k: number = start; k < valid.length; k++) {
          result[k] = PlaylistPersistence.fromPersisted(valid[k]);
        }
        break;
      }
      const chunkEnd: number = Math.min(start + HYDRATE_CONCURRENCY, valid.length);
      const remainingMs: number = Math.max(0, overallDeadlineMs - Date.now());
      const chunkPromises: Promise<Song>[] = [];
      for (let i: number = start; i < chunkEnd; i++) {
        chunkPromises.push(PlaylistPersistence.hydrateOne(client, valid[i], remainingMs));
      }
      const chunkResults: Song[] = await Promise.all(chunkPromises);
      for (let i: number = 0; i < chunkResults.length; i++) {
        result[start + i] = chunkResults[i];
      }
    }
    // 已被 .filter 过滤掉的位置留空，正常情况下不会发生。
    const compacted: Song[] = result.filter((s: Song | undefined): boolean => s !== undefined);
    return compacted;
  }

  private static async hydrateOne(client: SubsonicClient, item: PersistedSong,
    remainingMs: number): Promise<Song> {
    const fallback: Song = PlaylistPersistence.fromPersisted(item);
    if (remainingMs <= 0) {
      // 已超过总预算：直接返回持久化快照，不发起网络。
      return fallback;
    }
    try {
      const fresh: Song = await Promise.race<Song>([
        client.getSong(item.id),
        PlaylistPersistence.delayFallback(remainingMs, fallback)
      ]);
      return fresh;
    } catch (_err) {
      return fallback;
    }
  }

  private static delayFallback(ms: number, fallback: Song): Promise<Song> {
    return new Promise<Song>((resolve: (v: Song) => void): void => {
      setTimeout((): void => {
        resolve(fallback);
      }, ms);
    });
  }
}
