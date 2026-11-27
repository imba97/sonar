import { common } from '@kit.AbilityKit';
import { Album, AlbumDetailContainer, Song } from '../api/SubsonicTypes';
import { CoverCacheStore } from '../cache/CoverCacheStore';
import { SongCache } from '../cache/SongCache';
import { SongCacheStore } from '../cache/SongCacheStore';
import { MediaCacheScope } from '../cache/MediaCacheScope';
import { Logger } from '../common/Logger';
import { CancelToken } from '../network/transport/CancelToken';
import { BackgroundPlayback } from './BackgroundPlayback';
import { CoverCache } from './CoverCache';
import { MediaCenter } from './MediaCenter';
import { PlaybackAlbumRequests } from './PlaybackAlbumRequests';
import { PlaybackNavResult } from './PlaybackModeResolver';
import { PlaybackPresentation } from './PlaybackPresentation';
import { PlaybackQueue } from './PlaybackQueue';
import { buildNowPlayingTrack, NowPlayingTrack, PlaybackMode } from './PlaybackSnapshot';
import { PlaybackStore } from './PlaybackStore';
import { PlaybackTrackEngine } from './PlaybackTrackEngine';
import { PlaylistPersistence } from './PlaylistPersistence';
import { PlaylistStore } from './PlaylistStore';
import { PipelineOrchestrator } from './pipeline/PipelineOrchestrator';
import { PlaybackPipeline } from './pipeline/PlaybackPipeline';

export class PlaybackSession {
  readonly scope: MediaCacheScope;
  private readonly context: common.UIAbilityContext;
  private readonly persistence: PlaylistPersistence;
  private readonly queue: PlaybackQueue;
  private readonly presentation: PlaybackPresentation;
  private readonly engine: PlaybackTrackEngine;
  private readonly mediaCenter: MediaCenter;
  private readonly lifetime: CancelToken = new CancelToken();
  private readonly albums: PlaybackAlbumRequests;
  private operations: Promise<void> = Promise.resolve();
  get trackGeneration(): number { return this.engine.trackGeneration; }

  constructor(context: common.UIAbilityContext, scope: MediaCacheScope, mediaCenter: MediaCenter) {
    this.context = context;
    this.scope = scope;
    this.albums = new PlaybackAlbumRequests(this.lifetime, (): boolean => scope.isCurrent());
    this.mediaCenter = mediaCenter;
    this.persistence = new PlaylistPersistence(context, scope.key);
    this.queue = new PlaybackQueue(this.persistence, (): void => this.engine.refreshPreload());
    const player: PipelineOrchestrator = new PipelineOrchestrator();
    this.presentation = new PlaybackPresentation(this.queue, player);
    this.engine = new PlaybackTrackEngine(this.queue, player, this.presentation, scope.auth,
      (generation: number): void => { this.onTrackCompleted(generation); });
  }

  async initialize(): Promise<void> {
    CoverCache.setContext(this.context);
    CoverCacheStore.ensureInitialized();
    SongCache.setContext(this.context);
    SongCacheStore.ensureInitialized();
    BackgroundPlayback.setContext(this.context);
    this.mediaCenter.setContext(this.context);
    this.mediaCenter.setCommands({
      onPlay: (): Promise<void> => this.play(),
      onPause: (): Promise<void> => this.pause(),
      onNext: (): Promise<void> => this.playNext(true),
      onPrevious: (): Promise<void> => this.playPrevious(),
      onSeek: (position: number): Promise<void> => this.seekTo(position)
    });
    PlaybackStore.init();
    PlaylistStore.init();
    const results = await Promise.allSettled([
      this.engine.initialize(),
      this.initializeCaches(),
      this.queue.restore()
    ]);
    const player = results[0];
    if (player.status === 'rejected') {
      throw player.reason as Error;
    }
    this.presentation.publish();
    PlaybackPipeline.setNetworkPathChangedHandler((): Promise<void> =>
      this.run((): Promise<void> => this.engine.onNetworkPathChanged()));
  }

  private async initializeCaches(): Promise<void> {
    const results = await Promise.allSettled([SongCache.activate(this.scope), CoverCache.activate(this.scope)]);
    for (const result of results) {
      if (result.status === 'rejected') {
        Logger.warn('PlaybackSession', `open media cache failed: ${(result.reason as Error).message}`);
      }
    }
  }

  async release(keepPlaylist: boolean): Promise<void> {
    this.lifetime.cancel();
    PlaybackStore.setSessionReady(false);
    PlaybackPipeline.setNetworkPathChangedHandler(null);
    this.queue.checkpointPosition();
    const persist: Promise<void> = this.persistence.close(keepPlaylist);
    await this.operations;
    this.queue.clearDisplay();
    const results = await Promise.allSettled([
      this.engine.release(keepPlaylist),
      this.mediaCenter.release(),
      SongCache.release()
    ]);
    await persist;
    await CoverCache.releaseAll().catch((err: Error): void => {
      Logger.warn('PlaybackSession', `cover release failed: ${err.message}`);
    });
    for (const result of results) {
      if (result.status === 'rejected') {
        Logger.warn('PlaybackSession', `release failed: ${(result.reason as Error).message}`);
      }
    }
  }

  flushPersistence(): Promise<void> {
    this.queue.checkpointPosition();
    return this.persistence.flushPending();
  }

  playQueue(songs: Song[], index: number, coverArtId: string): Promise<void> {
    return this.runPlayback((): Promise<void> => this.replaceAndPlay(songs, index, coverArtId));
  }

  playAlbumAll(album: Album): Promise<void> {
    return this.albums.play(album.id, (loaded: AlbumDetailContainer, token: CancelToken): Promise<void> =>
      this.run(async (): Promise<void> => {
        if (token.isCancelled) {
          return;
        }
        if (loaded.song.length === 0) {
          throw new Error('EMPTY_ALBUM');
        }
        await this.replaceAndPlay(loaded.song, 0, album.coverArt ?? loaded.coverArt ?? '', 'listLoop');
      }));
  }

  enqueueNext(song: Song): Promise<void> {
    return this.run(async (): Promise<void> => {
      if (this.queue.length === 0) {
        await this.replaceAndPlay([song], 0, song.coverArt ?? '');
      } else {
        this.queue.insertNext(song);
      }
    });
  }

  appendToPlaylist(songs: Song[]): Promise<number> {
    return this.runCommand(async (): Promise<number> => this.queue.append(songs), 0);
  }

  appendAlbumToPlaylist(albumId: string): Promise<number> {
    return this.albums.append(albumId, (songs: Song[]): Promise<number> => this.appendToPlaylist(songs));
  }

  playPlaylistEntry(entryId: number): Promise<void> {
    return this.runPlayback((): Promise<void> => this.selectAndPlay(this.queue.indexOfEntry(entryId)));
  }

  removePlaylistEntry(entryId: number): Promise<void> {
    return this.run(async (): Promise<void> => {
      const index: number = this.queue.indexOfEntry(entryId);
      if (index < 0) {
        return;
      }
      const removingCurrent: boolean = index === this.queue.currentIndex;
      if (!removingCurrent || !this.engine.hasStream()) {
        this.queue.remove(index);
        if (removingCurrent) {
          this.presentation.publish();
        }
        return;
      }
      const autoPlay: boolean = this.engine.hasPlaybackIntent();
      const next: Song | null = this.queue.at(this.queue.replacementIndex());
      const preview: NowPlayingTrack | null = next === null ? null : this.preview(next);
      await this.engine.prepare(preview);
      if (this.isUsable()) {
        this.queue.remove(index);
        await this.engine.startSelected(autoPlay);
      }
    });
  }

  playNext(manual: boolean): Promise<void> {
    return this.runPlayback((): Promise<void> => this.advance(this.queue.next(manual)));
  }

  playPrevious(): Promise<void> {
    return this.runPlayback((): Promise<void> => this.advance(this.queue.previous()));
  }

  toggle(): Promise<void> {
    return this.runPlayback((): Promise<void> => this.engine.isPlaying() ? this.engine.pause() : this.playAvailable());
  }

  seekTo(positionMs: number, generation?: number): Promise<void> {
    return this.run((): Promise<void> => this.engine.seek(positionMs, generation));
  }

  setPlaybackMode(mode: PlaybackMode): PlaybackMode {
    const result: PlaybackMode = this.queue.setMode(mode);
    this.presentation.publish();
    return result;
  }

  private play(): Promise<void> {
    return this.runPlayback((): Promise<void> => this.playAvailable());
  }

  private pause(): Promise<void> {
    return this.runPlayback((): Promise<void> => this.engine.hasPlaybackIntent() ? this.engine.pause() : Promise.resolve());
  }

  private async playAvailable(): Promise<void> {
    if (this.engine.hasStream()) {
      await this.engine.play();
    } else if (this.queue.current() !== null) {
      await this.engine.startSelected();
    } else {
      await this.selectAndPlay(0);
    }
  }

  private async replaceAndPlay(songs: Song[], index: number, coverArtId: string, mode?: PlaybackMode): Promise<void> {
    if (songs.length === 0 || !this.isUsable()) {
      return;
    }
    const safe: number = Number.isInteger(index) && index >= 0 && index < songs.length ? index : 0;
    await this.engine.prepare(buildNowPlayingTrack(songs[safe], coverArtId));
    if (this.isUsable()) {
      if (mode !== undefined) {
        this.queue.setMode(mode);
      }
      this.queue.replace(songs, safe, coverArtId);
      await this.engine.startSelected();
    }
  }

  private selectAndPlay(index: number): Promise<void> {
    return this.switchTrack(index, (): void => this.queue.select(index));
  }

  private advance(plan: PlaybackNavResult): Promise<void> {
    return this.switchTrack(plan.index, (): void => this.queue.advance(plan));
  }

  private async switchTrack(index: number, apply: () => void): Promise<void> {
    const song: Song | null = this.queue.at(index);
    if (song !== null) {
      await this.engine.prepare(this.preview(song));
      if (this.isUsable()) {
        apply();
        await this.engine.startSelected();
      }
    }
  }

  private preview(song: Song): NowPlayingTrack {
    return buildNowPlayingTrack(song, this.queue.albumCoverArtId);
  }

  private onTrackCompleted(generation: number): void {
    void this.run(async (): Promise<void> => {
      if (this.engine.isCurrent(generation) && this.engine.hasPlaybackIntent()) {
        await this.advance(this.queue.next(false));
      }
    }).catch((err: Error): void => {
      Logger.warn('PlaybackSession', `advance failed: ${err.message}`);
    });
  }

  private isUsable(): boolean {
    return !this.lifetime.isCancelled && this.scope.isCurrent();
  }

  private run(work: () => Promise<void>): Promise<void> {
    return this.runCommand(work, undefined);
  }

  private runPlayback(work: () => Promise<void>): Promise<void> {
    this.albums.cancelPlay();
    return this.run(work);
  }

  private runCommand<T>(work: () => Promise<T>, fallback: T): Promise<T> {
    const task: Promise<T> = this.operations.then(async (): Promise<T> => {
      if (!this.isUsable()) {
        return fallback;
      }
      try {
        return await work();
      } catch (err) {
        if (!this.isUsable()) {
          return fallback;
        }
        throw err as Error;
      }
    });
    this.operations = task.then((): void => {}, (): void => {});
    return task;
  }
}
