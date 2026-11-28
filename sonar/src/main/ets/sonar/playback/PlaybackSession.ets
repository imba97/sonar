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
import { PlaybackQueueSelection, offlinePlaybackSelection } from './OfflinePlaybackQueue';
import { PlaybackAlbumRequests } from './PlaybackAlbumRequests';
import { PlaybackCommandQueue } from './PlaybackCommandQueue';
import { PlaybackNavResult } from './PlaybackModeResolver';
import { PlaybackPresentation } from './PlaybackPresentation';
import { PlaybackQueue } from './PlaybackQueue';
import { buildNowPlayingTrack, NowPlayingTrack, PlaybackMode } from './PlaybackSnapshot';
import { PlaybackStore } from './PlaybackStore';
import { PlaybackTrackEngine } from './PlaybackTrackEngine';
import { PlaylistPersistence } from './PlaylistPersistence';
import { EnqueueNextResult, PlaylistAppendResult } from './PlaylistResults';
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
  private readonly commands: PlaybackCommandQueue = new PlaybackCommandQueue((): boolean => this.isUsable());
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
      this.commands.run((): Promise<void> => this.engine.onNetworkPathChanged()));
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
    await this.commands.drain();
    if (keepPlaylist) {
      this.presentation.checkpointPosition();
    }
    const persist: Promise<void> = this.persistence.close(keepPlaylist);
    this.queue.clearDisplay();
    const playerReleased: Promise<void> = this.engine.release(keepPlaylist);
    const results = await Promise.allSettled([
      playerReleased,
      this.mediaCenter.release(),
      playerReleased.catch((): void => {}).then((): Promise<void> => SongCache.release())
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
    this.presentation.checkpointPosition();
    return this.persistence.flushPending();
  }

  playQueue(songs: Song[], index: number, coverArtId: string, offline: boolean): Promise<void> {
    if (songs.length === 0) {
      return Promise.resolve();
    }
    this.albums.cancelPlay();
    return this.commands.runLatestSelection(async (selection: CancelToken): Promise<void> => {
      const selected: PlaybackQueueSelection = offline ? await offlinePlaybackSelection(songs, index) : { songs, index };
      if (!selection.isCancelled) {
        await this.replaceAndPlay(selected.songs, selected.index, coverArtId, selection, offline);
      }
    });
  }

  playAlbumAll(album: Album): Promise<void> {
    return this.albums.play(album.id, (token: CancelToken): Promise<void> =>
      this.commands.runLatestSelection(async (): Promise<void> => {
        if (!token.isCancelled) {
          this.engine.suspendForAlbumLoad();
        }
      }), (loaded: AlbumDetailContainer, token: CancelToken): Promise<void> =>
      this.commands.runLatestSelection(async (selection: CancelToken): Promise<void> => {
        if (!token.isCancelled) {
          if (loaded.song.length === 0) {
            throw new Error('EMPTY_ALBUM');
          }
          await this.replaceAndPlay(loaded.song, 0, album.coverArt ?? loaded.coverArt ?? '', selection);
        }
      }));
  }

  enqueueNext(song: Song, fallbackCoverArtId: string): Promise<EnqueueNextResult> {
    return this.commands.runWithFallback<EnqueueNextResult>(async (): Promise<EnqueueNextResult> => {
      if (this.queue.length === 0) {
        await this.replaceAndPlay([song], 0, fallbackCoverArtId);
        return this.isUsable() ? 'selected' : 'unavailable';
      }
      this.queue.insertNext(song, fallbackCoverArtId);
      return 'queued';
    }, 'unavailable');
  }

  appendToPlaylist(songs: Song[], fallbackCoverArtId: string): Promise<PlaylistAppendResult> {
    return this.commands.runWithFallback<PlaylistAppendResult>(async (): Promise<PlaylistAppendResult> =>
      songs.length === 0 ? 'empty' : this.queue.append(songs, fallbackCoverArtId), 'unavailable');
  }

  appendAlbumToPlaylist(album: Album): Promise<PlaylistAppendResult> {
    return this.albums.append(album.id, (loaded: AlbumDetailContainer): Promise<PlaylistAppendResult> =>
      this.appendToPlaylist(loaded.song, loaded.coverArt || album.coverArt || ''));
  }

  playPlaylistEntry(entryId: number): Promise<void> {
    return this.runPlayback((): Promise<void> => this.selectAndPlay(this.queue.indexOfEntry(entryId)));
  }

  removePlaylistEntry(entryId: number): Promise<void> {
    return this.commands.run(async (): Promise<void> => {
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
      const replacement: number = this.queue.replacementIndex();
      const next: Song | null = this.queue.at(replacement);
      const preview: NowPlayingTrack | null = next === null ? null :
        buildNowPlayingTrack(next, this.queue.fallbackCoverArtAt(replacement), this.queue.isLocalOnlyAt(replacement));
      this.engine.prepare(preview, autoPlay);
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
    return this.runPlayback((): Promise<void> =>
      this.engine.isPlaybackRequested() ? this.engine.pause() : this.playAvailable());
  }

  seekTo(positionMs: number, generation?: number): Promise<void> {
    return this.commands.run((): Promise<void> => this.engine.seek(positionMs, generation));
  }

  setPlaybackMode(mode: PlaybackMode): Promise<void> {
    return this.commands.run(async (): Promise<void> => {
      if (this.queue.setMode(mode)) {
        this.presentation.publish();
      }
    });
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

  private async replaceAndPlay(songs: Song[], index: number, coverArtId: string, selection?: CancelToken,
    localOnly: boolean = false): Promise<void> {
    if (songs.length === 0 || !this.isUsable() || selection?.isCancelled) {
      return;
    }
    const safe: number = Number.isInteger(index) && index >= 0 && index < songs.length ? index : 0;
    this.engine.prepare(buildNowPlayingTrack(songs[safe], coverArtId, localOnly));
    this.queue.replace(songs, safe, coverArtId, localOnly);
    await this.engine.startSelected(true, selection);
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
      this.engine.prepare(buildNowPlayingTrack(song, this.queue.fallbackCoverArtAt(index), this.queue.isLocalOnlyAt(index)));
      apply();
      await this.engine.startSelected();
    }
  }

  private onTrackCompleted(generation: number): void {
    void this.commands.run(async (): Promise<void> => {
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

  private runPlayback(work: () => Promise<void>): Promise<void> {
    this.albums.cancelPlay();
    return this.commands.run(work);
  }
}
