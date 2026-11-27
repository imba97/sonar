import { common } from '@kit.AbilityKit';
import { avSession } from '@kit.AVSessionKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { Logger } from '../common/Logger';
import { CoverCache } from './CoverCache';
import { MediaCenterCommands, registerMediaCenterCommands } from './MediaCenterCommands';
import { toAVMetadata, toAVPlaybackState } from './MediaCenterPayload';
import { destroyMediaCenterSession } from './MediaCenterSessionRelease';
import { NowPlayingTrack, PlaybackSnapshot } from './PlaybackSnapshot';
import { PlaybackStore } from './PlaybackStore';

export { MediaCenterCommands } from './MediaCenterCommands';

const SESSION_NOT_FOUND: number = 6600102;

export class MediaCenter {
  private context: common.UIAbilityContext | null = null;
  private session: avSession.AVSession | null = null;
  private commands: MediaCenterCommands | null = null;
  private unsubscribe: (() => void) | null = null;
  private generation: number = 0;
  private pending: PlaybackSnapshot | null = null;
  private pumpTask: Promise<void> | null = null;
  private releaseTask: Promise<void> | null = null;
  private retirePending: boolean = false;
  private active: boolean = false;
  private sentTrack: NowPlayingTrack | null = null;
  private sentCover: image.PixelMap | null = null;
  private sentState: avSession.PlaybackState | null = null;
  private sentStateTrackId: string = '';
  private sentPosition: number = -1;

  setContext(context: common.UIAbilityContext): void {
    this.context = context;
    if (this.unsubscribe === null) {
      this.unsubscribe = PlaybackStore.subscribe((snapshot: PlaybackSnapshot): void => {
        void this.enqueue(snapshot);
      });
    }
  }

  setCommands(commands: MediaCenterCommands): void {
    this.commands = commands;
  }

  // The player also calls this when it finishes loading artwork asynchronously.
  apply(snapshot: PlaybackSnapshot, cover: image.PixelMap | null): Promise<void> {
    const current: PlaybackSnapshot = PlaybackStore.get();
    if (current.track?.id !== snapshot.track?.id || current.track?.coverArtId !== snapshot.track?.coverArtId) {
      return Promise.resolve();
    }
    if (cover !== null && MediaCenter.cachedCover(current.track) !== cover) {
      return Promise.resolve();
    }
    return this.enqueue(current);
  }

  syncPlaybackState(snapshot: PlaybackSnapshot): Promise<void> {
    return this.apply(snapshot, null);
  }

  release(): Promise<void> {
    this.generation++;
    this.pending = null;
    this.context = null;
    this.commands = null;
    this.unsubscribe?.();
    this.unsubscribe = null;
    if (this.releaseTask === null) {
      this.releaseTask = this.finishRelease();
    }
    return this.releaseTask;
  }

  private async finishRelease(): Promise<void> {
    try {
      await this.pumpTask;
      this.retirePending = this.session !== null;
      await this.destroySession();
    } finally {
      this.active = false;
      this.resetPublished();
      this.releaseTask = null;
      this.startPump();
    }
  }

  private enqueue(snapshot: PlaybackSnapshot): Promise<void> {
    if (this.context === null) {
      return Promise.resolve();
    }
    this.pending = snapshot;
    this.startPump();
    return this.pumpTask ?? Promise.resolve();
  }

  private startPump(): void {
    if (this.pumpTask === null && this.releaseTask === null && this.pending !== null && this.context !== null) {
      const generation: number = this.generation;
      this.pumpTask = Promise.resolve().then(() => this.pump(generation));
    }
  }

  private async pump(generation: number): Promise<void> {
    try {
      // Keep a single pending update while an AVSession call is in flight.
      while (this.pending !== null && generation === this.generation) {
        const snapshot: PlaybackSnapshot = this.pending;
        this.pending = null;
        try {
          await this.publishUpdate(snapshot, generation);
        } catch (err) {
          Logger.warn('MediaCenter', `publish failed: ${(err as Error).message}`);
        }
      }
    } finally {
      this.pumpTask = null;
    }
  }

  private async publishUpdate(snapshot: PlaybackSnapshot, generation: number): Promise<void> {
    const track: NowPlayingTrack | null = snapshot.track;
    if (track === null) {
      await this.hideSession();
      return;
    }
    const session: avSession.AVSession | null = await this.ensureSession(generation);
    if (session === null || this.isSuperseded(generation)) {
      return;
    }
    const cover: image.PixelMap | null = MediaCenter.cachedCover(track);
    if (this.metadataChanged(track, cover)) {
      try {
        await session.setAVMetadata(toAVMetadata(track, cover));
        this.sentTrack = track;
        this.sentCover = cover;
      } catch (err) {
        Logger.warn('MediaCenter', `setAVMetadata failed: ${(err as Error).message}`);
      }
    }
    if (this.isSuperseded(generation)) {
      return;
    }
    await this.publishState(session, snapshot, track.id);
    if (!this.active && !this.isSuperseded(generation)) {
      await session.activate();
      this.active = true;
    }
  }

  private isSuperseded(generation: number): boolean {
    return generation !== this.generation || this.pending !== null;
  }

  private async publishState(session: avSession.AVSession, snapshot: PlaybackSnapshot, trackId: string): Promise<void> {
    const state: avSession.PlaybackState = toAVPlaybackState(snapshot);
    if (this.sentState === state && this.sentPosition === snapshot.positionMs && this.sentStateTrackId === trackId) {
      return;
    }
    try {
      await session.setAVPlaybackState({
        state: state,
        speed: 1.0,
        position: { elapsedTime: snapshot.positionMs, updateTime: Date.now() }
      });
      this.sentState = state;
      this.sentPosition = snapshot.positionMs;
      this.sentStateTrackId = trackId;
    } catch (err) {
      Logger.warn('MediaCenter', `setAVPlaybackState failed: ${(err as Error).message}`);
    }
  }

  private async hideSession(): Promise<void> {
    if (this.session !== null && this.active) {
      await this.session.deactivate();
      this.active = false;
    }
    this.resetPublished();
  }

  private resetPublished(): void {
    this.sentTrack = null;
    this.sentCover = null;
    this.sentState = null;
    this.sentStateTrackId = '';
    this.sentPosition = -1;
  }

  private async ensureSession(generation: number): Promise<avSession.AVSession | null> {
    if (this.retirePending) {
      await this.destroySession();
      if (this.retirePending) {
        return null;
      }
    }
    if (this.session !== null || this.context === null || generation !== this.generation) {
      return this.session;
    }
    try {
      const session: avSession.AVSession = await avSession.createAVSession(this.context, 'sonar_audio_session', 'audio');
      this.session = session;
      if (generation === this.generation) {
        registerMediaCenterCommands(session, (): MediaCenterCommands | null => {
          return generation === this.generation && this.session === session && this.active ? this.commands : null;
        });
      }
      return session;
    } catch (err) {
      Logger.warn('MediaCenter', `createAVSession failed: ${(err as Error).message}`);
      return null;
    }
  }

  private async destroySession(): Promise<void> {
    const session: avSession.AVSession | null = this.session;
    if (session !== null) {
      try {
        await destroyMediaCenterSession(session);
      } catch (err) {
        if ((err as BusinessError).code !== SESSION_NOT_FOUND) {
          Logger.warn('MediaCenter', `destroy failed: ${(err as Error).message}`);
          return;
        }
      }
    }
    this.session = null;
    this.retirePending = false;
  }

  private metadataChanged(track: NowPlayingTrack, cover: image.PixelMap | null): boolean {
    const sent: NowPlayingTrack | null = this.sentTrack;
    return sent === null || sent.id !== track.id || sent.title !== track.title || sent.artist !== track.artist ||
      sent.album !== track.album || sent.durationMs !== track.durationMs || sent.coverArtId !== track.coverArtId ||
      this.sentCover !== cover;
  }

  private static cachedCover(track: NowPlayingTrack | null): image.PixelMap | null {
    return track !== null && track.coverArtId.length > 0 ? CoverCache.getDisplaySource(track.coverArtId).pixelMap : null;
  }
}
