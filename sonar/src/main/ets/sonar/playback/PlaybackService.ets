import { common } from '@kit.AbilityKit';
import { Album, Song } from '../api/SubsonicTypes';
import { AuthStore, SavedAuth } from '../auth/AuthStore';
import { MediaCacheScope } from '../cache/MediaCacheScope';
import { Logger } from '../common/Logger';
import { MediaCenter } from './MediaCenter';
import { PlaybackMode, PlaybackSnapshot } from './PlaybackSnapshot';
import { PlaylistSnapshot } from './PlaylistSnapshot';
import { PlaylistPersistence } from './PlaylistPersistence';
import { EnqueueNextResult, PlaylistAppendResult } from './PlaylistResults';
import { PlaylistStore } from './PlaylistStore';
import { PlaybackSession } from './PlaybackSession';
import { PlaybackStore } from './PlaybackStore';

export interface PlaybackSeekTarget {
  readonly isCurrent: () => boolean;
  readonly seekTo: (positionMs: number) => Promise<void>;
}

/** 播放域对外入口。账号初始化和关闭串行执行，避免新旧原生资源交叠。 */
export class PlaybackService {
  private static context: common.UIAbilityContext | null = null;
  private static session: PlaybackSession | null = null;
  private static lifecycle: Promise<void> = Promise.resolve();
  private static readonly mediaCenter: MediaCenter = new MediaCenter();

  static setContext(context: common.UIAbilityContext): void {
    PlaybackService.context = context;
  }

  static initialize(scope: MediaCacheScope): Promise<void> {
    return PlaybackService.transition(async (): Promise<void> => {
      const context: common.UIAbilityContext | null = PlaybackService.context;
      if (context === null || !scope.isCurrent() || PlaybackService.session?.scope.auth === scope.auth) {
        return;
      }
      await PlaybackService.releaseSession(true);
      if (context !== PlaybackService.context || !scope.isCurrent()) {
        return;
      }
      const session: PlaybackSession = new PlaybackSession(context, scope, PlaybackService.mediaCenter);
      try {
        await session.initialize();
      } catch (err) {
        await session.release(true);
        throw err as Error;
      }
      if (context === PlaybackService.context && scope.isCurrent()) {
        PlaybackService.session = session;
        PlaybackStore.setSessionReady(true);
      } else {
        await session.release(true);
      }
    });
  }

  static shutdown(): Promise<void> {
    PlaybackService.context = null;
    return PlaybackService.suspendAccount();
  }

  static suspendAccount(): Promise<void> {
    return PlaybackService.transition((): Promise<void> => PlaybackService.releaseSession(true));
  }

  static signOut(context: common.UIAbilityContext | null, auth: SavedAuth | null): Promise<void> {
    return PlaybackService.transition(async (): Promise<void> => {
      const clearedKey: string | undefined = PlaybackService.session?.scope.key;
      await PlaybackService.releaseSession(false);
      if (context !== null && auth !== null) {
        const scope: MediaCacheScope = new MediaCacheScope(context.cacheDir, context.filesDir, auth);
        if (scope.key !== clearedKey) {
          // Ability teardown may already have saved and released the runtime.
          const persistence: PlaylistPersistence = new PlaylistPersistence(context, scope.key);
          await persistence.close(false);
        }
      }
    });
  }

  static async flushPersistence(): Promise<void> {
    await PlaybackService.session?.flushPersistence();
  }

  static async playAlbumAll(album: Album): Promise<void> {
    const session: PlaybackSession | null = await PlaybackService.readySession();
    if (session === null) {
      throw new Error('Playback session unavailable');
    }
    await session.playAlbumAll(album);
  }

  static async playQueue(songs: Song[], index: number, albumCoverArtId: string = '', offline: boolean = false):
    Promise<void> {
    const session: PlaybackSession | null = await PlaybackService.readySession();
    if (session === null) {
      throw new Error('Playback session unavailable');
    }
    await session.playQueue(songs, index, albumCoverArtId, offline);
  }

  static async enqueueNext(song: Song, fallbackCoverArtId: string = ''): Promise<EnqueueNextResult> {
    return await (await PlaybackService.readySession())?.enqueueNext(song, fallbackCoverArtId) ?? 'unavailable';
  }

  static async appendToPlaylist(songs: Song[], fallbackCoverArtId: string = ''): Promise<PlaylistAppendResult> {
    return await (await PlaybackService.readySession())?.appendToPlaylist(songs, fallbackCoverArtId) ?? 'unavailable';
  }

  static async appendAlbumToPlaylist(album: Album): Promise<PlaylistAppendResult> {
    return await (await PlaybackService.readySession())?.appendAlbumToPlaylist(album) ?? 'unavailable';
  }

  static async playPlaylistEntry(entryId: number): Promise<void> {
    await PlaybackService.session?.playPlaylistEntry(entryId);
  }

  static async removePlaylistEntry(entryId: number): Promise<void> {
    await PlaybackService.session?.removePlaylistEntry(entryId);
  }

  static async setPlaybackMode(mode: PlaybackMode): Promise<void> {
    await PlaybackService.session?.setPlaybackMode(mode);
  }

  static async toggle(): Promise<void> {
    await PlaybackService.session?.toggle();
  }

  static async playNext(manual: boolean = true): Promise<void> {
    await PlaybackService.session?.playNext(manual);
  }

  static async playPrevious(): Promise<void> {
    await PlaybackService.session?.playPrevious();
  }

  static beginSeek(): PlaybackSeekTarget | null {
    const session: PlaybackSession | null = PlaybackService.session;
    if (session === null || !PlaybackStore.get().display.canSeek()) {
      return null;
    }
    const generation: number = session.trackGeneration;
    const target: PlaybackSeekTarget = {
      isCurrent: (): boolean => PlaybackService.session === session && session.trackGeneration === generation,
      seekTo: (positionMs: number): Promise<void> => session.seekTo(positionMs, generation)
    };
    return target;
  }

  static getSnapshot(): PlaybackSnapshot {
    return PlaybackStore.get();
  }

  static isSessionReady(): boolean {
    return PlaybackStore.isSessionReady();
  }

  static getPlaylistSnapshot(): PlaylistSnapshot {
    return PlaylistStore.get();
  }

  private static async readySession(): Promise<PlaybackSession | null> {
    const auth: SavedAuth | null = AuthStore.getInstance().getCredentials();
    await PlaybackService.lifecycle;
    const session: PlaybackSession | null = PlaybackService.session;
    return session !== null && session.scope.auth === auth && session.scope.isCurrent() ? session : null;
  }

  private static transition(work: () => Promise<void>): Promise<void> {
    const task: Promise<void> = PlaybackService.lifecycle.then(work);
    PlaybackService.lifecycle = task.catch((err: Error): void => {
      Logger.warn('PlaybackService', `lifecycle operation failed: ${err.message}`);
    });
    return task;
  }

  private static async releaseSession(keepPlaylist: boolean): Promise<void> {
    const session: PlaybackSession | null = PlaybackService.session;
    PlaybackService.session = null;
    if (session !== null) {
      await session.release(keepPlaylist);
    }
  }
}
