import { Song } from '../api/SubsonicTypes';
import { CoverCacheStore } from '../cache/CoverCacheStore';
import { Logger } from '../common/Logger';
import { CoverCache } from './CoverCache';
import {
  buildNowPlayingTrack, NowPlayingTrack, PlaybackDisplayState, PlaybackPhase, PlaybackSnapshot
} from './PlaybackSnapshot';
import { PlaybackStore } from './PlaybackStore';
import { PlaybackQueue } from './PlaybackQueue';
import { PlaySinkPhase } from './pipeline/AudioRenderSink';
import { PipelineOrchestrator } from './pipeline/PipelineOrchestrator';

export class PlaybackPresentation {
  private readonly queue: PlaybackQueue;
  private readonly player: PipelineOrchestrator;
  private preview: NowPlayingTrack | null = null;
  private autoPlayPending: boolean = false;
  private coverId: string = '';
  private artworkTrackId: string = '';
  private artworkCacheOnly: boolean = false;
  private unsubscribeArtwork: (() => void) | null = null;
  private coverRevision: number = 0;
  private frozenPosition: number = 0;
  phase: PlaybackPhase = 'idle';
  buffering: boolean = false;
  snapshot: PlaybackSnapshot = PlaybackSnapshot.idle();

  constructor(queue: PlaybackQueue, player: PipelineOrchestrator) {
    this.queue = queue;
    this.player = player;
  }

  showPreview(track: NowPlayingTrack, autoPlay: boolean): void {
    this.preview = track;
    this.autoPlayPending = autoPlay;
    this.buffering = false;
    this.publish();
  }

  beginTrack(autoPlay: boolean): void {
    this.clearPreview();
    this.phase = 'loading';
    this.autoPlayPending = autoPlay;
    this.publish();
  }

  clearPreview(): void {
    this.preview = null;
  }

  showPaused(): void {
    this.phase = 'paused';
    this.publish();
  }

  settleCancelledStart(cancelled: boolean): void {
    if (cancelled && this.player.getActiveStreamResource() === null) {
      this.showPaused();
    }
  }

  enterBuffering(position: number): void {
    this.buffering = true;
    this.frozenPosition = position;
    if (this.phase === 'playing') {
      this.phase = 'paused';
    }
    this.publish();
  }

  updateFrozenPosition(position: number): void {
    this.frozenPosition = position;
  }

  positionMs(): number {
    if (this.buffering) {
      return this.frozenPosition;
    }
    return this.player.getActiveStreamResource() !== null ? this.player.getPositionMs() : this.queue.resumePositionMs;
  }

  checkpointPosition(): void {
    const phase: PlaySinkPhase = this.player.getPhase();
    const activeId: string | undefined = this.player.getActiveStreamResource()?.songId;
    if (activeId !== undefined && activeId === this.queue.current()?.id &&
      (phase === 'playing' || phase === 'paused' || this.player.isBuffering())) {
      this.queue.updatePosition(this.player.getResumePositionMs(), true);
    } else {
      this.queue.checkpointPosition();
    }
  }

  publish(): void {
    const track: NowPlayingTrack | null = this.preview ?? this.resolveTrack();
    const position: number = this.preview !== null || track === null ? 0 : this.displayPositionMs();
    this.updateArtwork(track);
    const phase: PlaybackPhase = this.preview !== null ? 'loading' : this.phase;
    const awaitingStream: boolean = phase === 'loading' && this.player.getActiveStreamResource() === null;
    const playRequested: boolean = track !== null && (this.preview !== null || awaitingStream ?
      this.autoPlayPending : this.player.isPlaybackRequested());
    let display: PlaybackDisplayState = this.snapshot.display;
    const sameTrack: boolean = display.track === track || display.track?.matches(track) === true;
    if (!sameTrack || display.phase !== phase || display.coverRevision !== this.coverRevision ||
      display.isBuffering !== this.buffering || display.playRequested !== playRequested) {
      display = new PlaybackDisplayState(track, phase, this.coverRevision, this.buffering, playRequested);
    }
    this.snapshot = new PlaybackSnapshot(display, position, this.queue.playbackMode);
    PlaybackStore.publish(this.snapshot);
  }

  private displayPositionMs(): number {
    return !this.buffering && (this.phase === 'idle' || this.phase === 'loading') ?
      this.queue.resumePositionMs : this.positionMs();
  }

  reset(): void {
    this.phase = 'idle';
    this.buffering = false;
    this.frozenPosition = 0;
    this.preview = null;
    this.publish();
  }

  private resolveTrack(): NowPlayingTrack | null {
    const song: Song | null = this.queue.current();
    if (song === null) {
      return null;
    }
    const index: number = this.queue.currentIndex;
    const track: NowPlayingTrack = buildNowPlayingTrack(song, this.queue.fallbackCoverArtAt(index),
      this.queue.isLocalOnlyAt(index));
    if (this.phase !== 'idle' && this.phase !== 'loading') {
      const duration: number = this.player.getDurationMs();
      if (duration > 0) {
        return new NowPlayingTrack(track.id, track.title, track.artist, track.album, track.coverArtId, duration,
          track.localOnly);
      }
    }
    return track;
  }

  private updateArtwork(track: NowPlayingTrack | null): void {
    const coverId: string = track?.coverArtId ?? '';
    const trackId: string = track?.id ?? '';
    const cacheOnly: boolean = track?.localOnly === true;
    if (coverId === this.coverId && trackId === this.artworkTrackId && cacheOnly === this.artworkCacheOnly) {
      return;
    }
    this.artworkTrackId = trackId;
    this.artworkCacheOnly = cacheOnly;
    if (coverId !== this.coverId) {
      this.unsubscribeArtwork?.();
      this.coverId = coverId;
      this.coverRevision++;
      this.unsubscribeArtwork = coverId.length === 0 ? null : CoverCacheStore.subscribeCover(coverId, (): void => {
        if (this.coverId === coverId) {
          this.coverRevision++;
          this.publish();
        }
      });
    }
    CoverCache.pin(coverId, cacheOnly);
    if (coverId.length > 0) {
      void this.loadArtwork(coverId);
    }
  }

  private async loadArtwork(coverId: string): Promise<void> {
    try {
      await CoverCache.load(coverId);
    } catch (err) {
      Logger.warn('PlaybackPresentation', `cover load failed: ${(err as Error).message}`);
    }
  }

  static fromSink(phase: PlaySinkPhase): PlaybackPhase {
    if (phase === 'error' || phase === 'playing' || phase === 'paused' || phase === 'loading') {
      return phase;
    }
    return 'idle';
  }
}
