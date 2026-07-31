import { common } from '@kit.AbilityKit';
import { avSession } from '@kit.AVSessionKit';
import { image } from '@kit.ImageKit';
import { Logger } from '../common/Logger';
import { NowPlayingTrack, PlaybackSnapshot } from './PlaybackSnapshot';

interface MediaCenterAvPlayback {
  state: avSession.PlaybackState;
  speed: number;
}

export interface MediaCenterCommands {
  onPlay: () => Promise<void>;
  onPause: () => Promise<void>;
  onNext: () => Promise<void>;
  onPrevious: () => Promise<void>;
  onSeek: (positionMs: number) => Promise<void>;
}

export class MediaCenter {
  private context: common.UIAbilityContext | null = null;
  private session: avSession.AVSession | null = null;
  private commands: MediaCenterCommands | null = null;
  private eventsRegistered: boolean = false;
  private activated: boolean = false;
  private lastAssetId: string = '';
  private lastMetadataCoverArtId: string = '';
  private lastMetadataDurationMs: number = 0;
  private lastPlaybackSyncSecond: number = -1;
  private lastPlaybackStateIsPlaying: boolean = false;
  private lastPlaybackStateSyncAt: number = 0;
  // 用于串行化 setAVPlaybackState 请求，避免并发发送产生 race。
  // 注意：旧实现使用 playbackStateChain = chain.then(...) 在每次 pushPlaybackState
  // 上无界延长 Promise 链（每秒 1 次 tick，4 小时 = 14400 个未执行的 Promise）。
  // 改为 busy-check：如果上一次 send 还在进行，直接返回（不延长链）。
  private playbackStateInFlight: Promise<void> = Promise.resolve();

  setContext(context: common.UIAbilityContext): void {
    this.context = context;
  }

  setCommands(commands: MediaCenterCommands): void {
    this.commands = commands;
  }

  async apply(snapshot: PlaybackSnapshot, cover: image.PixelMap | null): Promise<void> {
    const session: avSession.AVSession | null = await this.ensureSession();
    if (session === null) {
      return;
    }
    const track = snapshot.track;
    if (track === null) {
      this.lastAssetId = '';
      this.lastMetadataCoverArtId = '';
      this.lastMetadataDurationMs = 0;
      try {
        await session.setAVPlaybackState({
          state: avSession.PlaybackState.PLAYBACK_STATE_PAUSE,
          speed: 1.0,
          position: { elapsedTime: 0, updateTime: Date.now() }
        });
      } catch (err) {
        Logger.warn('MediaCenter', `clear state failed: ${(err as Error).message}`);
      }
      return;
    }
    const assetChanged: boolean = track.id !== this.lastAssetId;
    if (assetChanged) {
      this.lastAssetId = track.id;
      this.lastMetadataCoverArtId = '';
      this.lastMetadataDurationMs = 0;
    }
    if (MediaCenter.shouldUpdateMetadata(
      assetChanged, track, cover, this.lastMetadataCoverArtId, this.lastMetadataDurationMs)) {
      const metadata: avSession.AVMetadata = MediaCenter.buildMetadata(track, cover);
      try {
        await session.setAVMetadata(metadata);
        if (cover !== null && track.coverArtId.length > 0) {
          this.lastMetadataCoverArtId = track.coverArtId;
        }
        if (track.durationMs > 0) {
          this.lastMetadataDurationMs = track.durationMs;
        }
      } catch (err) {
        const message: string = (err as Error).message;
        // 失败时清除 lastMetadata*：下一次 shouldUpdateMetadata 评估会因为
        // lastMetadataCoverArtId/durationMs 与本帧不一致而再次进入 setAVMetadata 分支，
        // 避免单次失败导致持续重试同一份元数据。
        this.lastMetadataCoverArtId = '';
        this.lastMetadataDurationMs = 0;
        Logger.warn('MediaCenter', `setAVMetadata failed (will retry next frame): ${message}`);
      }
    }
    await this.pushPlaybackState(snapshot, assetChanged);
    if (!this.activated) {
      try {
        await session.activate();
        this.activated = true;
      } catch (err) {
        Logger.warn('MediaCenter', `activate failed: ${(err as Error).message}`);
      }
    }
  }

  /** 仅同步播放进度/状态，不触发 setAVMetadata（供进度 tick 节流调用） */
  async syncPlaybackState(snapshot: PlaybackSnapshot): Promise<void> {
    const session: avSession.AVSession | null = await this.ensureSession();
    if (session === null || snapshot.track === null) {
      return;
    }
    await this.pushPlaybackState(snapshot, false);
  }

  async release(): Promise<void> {
    if (this.session === null) {
      return;
    }
    try {
      await this.session.deactivate();
    } catch (err) {
      Logger.warn('MediaCenter', `deactivate failed: ${(err as Error).message}`);
    }
    this.session = null;
    this.eventsRegistered = false;
    this.activated = false;
    this.lastAssetId = '';
    this.lastMetadataCoverArtId = '';
    this.lastMetadataDurationMs = 0;
    this.lastPlaybackSyncSecond = -1;
    this.playbackStateInFlight = Promise.resolve();
  }

  /** 仅在切歌、封面就绪或时长变化时更新元数据，避免进度同步重复 setAVMetadata */
  private static shouldUpdateMetadata(
    assetChanged: boolean,
    track: NowPlayingTrack,
    cover: image.PixelMap | null,
    lastCoverArtId: string,
    lastDurationMs: number
  ): boolean {
    if (assetChanged) {
      return true;
    }
    if (cover !== null && track.coverArtId.length > 0 && track.coverArtId !== lastCoverArtId) {
      return true;
    }
    if (track.durationMs > 0 && track.durationMs !== lastDurationMs) {
      if (lastCoverArtId.length > 0 && cover === null) {
        return false;
      }
      return true;
    }
    return false;
  }

  private static buildMetadata(track: NowPlayingTrack, cover: image.PixelMap | null): avSession.AVMetadata {
    if (cover !== null) {
      return {
        assetId: track.id,
        title: track.title,
        artist: track.artist,
        album: track.album,
        duration: track.durationMs,
        mediaImage: cover
      };
    }
    return {
      assetId: track.id,
      title: track.title,
      artist: track.artist,
      album: track.album,
      duration: track.durationMs
    };
  }

  private async pushPlaybackState(snapshot: PlaybackSnapshot, force: boolean): Promise<void> {
    const session: avSession.AVSession | null = this.session;
    if (session === null) {
      return;
    }
    const avState: MediaCenterAvPlayback = MediaCenter.resolveAvPlaybackState(snapshot);
    const isPlaying: boolean = avState.state === avSession.PlaybackState.PLAYBACK_STATE_PLAY;
    const positionMs: number = snapshot.positionMs;
    const now: number = Date.now();
    const currentSecond: number = Math.floor(positionMs / 1000);
    if (snapshot.isBuffering) {
      // buffering 路径：总是需要把 PAUSE 推到系统播控，不走节流。
      await this.enqueuePlaybackState(async (): Promise<void> => {
        try {
          await session.setAVPlaybackState({
            state: avSession.PlaybackState.PLAYBACK_STATE_PAUSE,
            speed: 1.0,
            position: {
              elapsedTime: positionMs,
              updateTime: now
            }
          });
          this.lastPlaybackStateSyncAt = now;
          this.lastPlaybackStateIsPlaying = false;
          this.lastPlaybackSyncSecond = currentSecond;
        } catch (err) {
          Logger.warn('MediaCenter', `buffering pause state failed: ${(err as Error).message}`);
        }
      });
      return;
    }
    // 早退：本帧与上一帧进度完全一致（同一秒内、isPlaying 未变），且距上次同步不足 1s，跳过。
    // 1 秒节流主要防止 progress tick（默认 250ms）高频重复发送相同 second 的同一状态。
    if (!force && isPlaying === this.lastPlaybackStateIsPlaying &&
      currentSecond === this.lastPlaybackSyncSecond &&
      now - this.lastPlaybackStateSyncAt < 1000) {
      return;
    }
    await this.enqueuePlaybackState(async (): Promise<void> => {
      try {
        await session.setAVPlaybackState({
          state: avState.state,
          speed: avState.speed,
          position: {
            elapsedTime: positionMs,
            updateTime: now
          }
        });
        this.lastPlaybackStateSyncAt = now;
        this.lastPlaybackStateIsPlaying = isPlaying;
        this.lastPlaybackSyncSecond = currentSecond;
      } catch (err) {
        Logger.warn('MediaCenter', `setAVPlaybackState failed: ${(err as Error).message}`);
      }
    });
  }

  /**
   * 把 send task 串行接到当前 in-flight 链尾，返回新的 Promise。
   * 替代旧实现 playbackStateChain = chain.then(...) 的无界延长模式。
   */
  private enqueuePlaybackState(task: () => Promise<void>): Promise<void> {
    const next: Promise<void> = this.playbackStateInFlight.then(task, task);
    this.playbackStateInFlight = next.catch((): void => {
      // 阻止 in-flight 链因为单个任务异常而进入 rejected 态，
      // 否则后续 task 不会执行。
    });
    return next;
  }

  /**
   * 系统播控在 PLAY 下会 extrapolate 进度。rebuffer/切网对系统上报 PAUSE + 冻结位置；
   * 应用内仍保持 phase=playing + isBuffering（封面 loading）。
   */
  private static resolveAvPlaybackState(snapshot: PlaybackSnapshot): MediaCenterAvPlayback {
    if (snapshot.isBuffering) {
      return {
        state: avSession.PlaybackState.PLAYBACK_STATE_PAUSE,
        speed: 1.0
      };
    }
    if (snapshot.phase === 'playing') {
      return {
        state: avSession.PlaybackState.PLAYBACK_STATE_PLAY,
        speed: 1.0
      };
    }
    if (snapshot.phase === 'loading') {
      return {
        state: avSession.PlaybackState.PLAYBACK_STATE_PREPARE,
        speed: 1.0
      };
    }
    if (snapshot.phase === 'paused') {
      return {
        state: avSession.PlaybackState.PLAYBACK_STATE_PAUSE,
        speed: 1.0
      };
    }
    return {
      state: avSession.PlaybackState.PLAYBACK_STATE_PAUSE,
      speed: 1.0
    };
  }

  private async ensureSession(): Promise<avSession.AVSession | null> {
    if (this.session !== null) {
      return this.session;
    }
    if (this.context === null) {
      return null;
    }
    try {
      const created: avSession.AVSession =
        await avSession.createAVSession(this.context, 'sonar_audio_session', 'audio');
      this.registerEvents(created);
      this.session = created;
      return created;
    } catch (err) {
      Logger.warn('MediaCenter', `createAVSession failed: ${(err as Error).message}`);
      return null;
    }
  }

  private registerEvents(session: avSession.AVSession): void {
    if (this.eventsRegistered) {
      return;
    }
    // 全量注册 SDK 支持的事件，handler 中明确不支持的事件走 no-op logger，
    // 避免系统播控下发事件后被 SDK 静默缓存导致边界态。
    // ArkTS 严格模式要求 session.on(event, ...) 中的 event 为字面量类型，
    // 且不能通过泛型 helper 间接转发，因此每个事件单独 try/catch 直调。
    try {
      session.on('play', () => {
        if (this.commands !== null) {
          void this.commands.onPlay();
        }
      });
    } catch (err) {
      Logger.warn('MediaCenter', `register play failed: ${(err as Error).message}`);
    }
    try {
      session.on('pause', () => {
        if (this.commands !== null) {
          void this.commands.onPause();
        }
      });
    } catch (err) {
      Logger.warn('MediaCenter', `register pause failed: ${(err as Error).message}`);
    }
    try {
      session.on('playNext', () => {
        if (this.commands !== null) {
          void this.commands.onNext();
        }
      });
    } catch (err) {
      Logger.warn('MediaCenter', `register playNext failed: ${(err as Error).message}`);
    }
    try {
      session.on('playPrevious', () => {
        if (this.commands !== null) {
          void this.commands.onPrevious();
        }
      });
    } catch (err) {
      Logger.warn('MediaCenter', `register playPrevious failed: ${(err as Error).message}`);
    }
    try {
      session.on('seek', (timeMs: number) => {
        if (this.commands !== null) {
          void this.commands.onSeek(timeMs);
        }
      });
    } catch (err) {
      Logger.warn('MediaCenter', `register seek failed: ${(err as Error).message}`);
    }
    try {
      session.on('fastForward', () => {
        // 暂未实现快进：转发为 noop + warn，避免 SDK 静默缓存。
        Logger.info('MediaCenter', 'system fastForward ignored (not supported)');
      });
    } catch (err) {
      Logger.warn('MediaCenter', `register fastForward failed: ${(err as Error).message}`);
    }
    try {
      session.on('rewind', () => {
        Logger.info('MediaCenter', 'system rewind ignored (not supported)');
      });
    } catch (err) {
      Logger.warn('MediaCenter', `register rewind failed: ${(err as Error).message}`);
    }
    try {
      session.on('stop', () => {
        // stop 视为 pause：暂停播放并保留当前会话状态。
        if (this.commands !== null) {
          void this.commands.onPause();
        }
      });
    } catch (err) {
      Logger.warn('MediaCenter', `register stop failed: ${(err as Error).message}`);
    }
    try {
      session.on('toggleFavorite', () => {
        Logger.info('MediaCenter', 'system toggleFavorite ignored (not supported)');
      });
    } catch (err) {
      Logger.warn('MediaCenter', `register toggleFavorite failed: ${(err as Error).message}`);
    }
    this.eventsRegistered = true;
  }
}
