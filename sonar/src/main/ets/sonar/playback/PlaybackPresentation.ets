import { Song } from '../api/SubsonicTypes';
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
  private artworkRequest: number = 0;
  private coverRevision: number = 0;
  private coverLoading: boolean = false;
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
    const localOnly: boolean = this.player.getActiveStreamResource()?.localOnly === true;
    if (!sameTrack || display.phase !== phase || display.coverRevision !== this.coverRevision ||
      display.isBuffering !== this.buffering || display.playRequested !== playRequested || display.localOnly !== localOnly) {
      display = new PlaybackDisplayState(track, phase, this.coverRevision, this.buffering, playRequested, localOnly);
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
    const track: NowPlayingTrack = buildNowPlayingTrack(song, this.queue.fallbackCoverArtAt(this.queue.currentIndex));
    if (this.phase !== 'idle' && this.phase !== 'loading') {
      const duration: number = this.player.getDurationMs();
      if (duration > 0) {
        return new NowPlayingTrack(track.id, track.title, track.artist, track.album, track.coverArtId, duration);
      }
    }
    return track;
  }

  private updateArtwork(track: NowPlayingTrack | null): void {
    const coverId: string = track?.coverArtId ?? '';
    const trackId: string = track?.id ?? '';
    const trackChanged: boolean = trackId !== this.artworkTrackId;
    this.artworkTrackId = trackId;
    if (coverId === this.coverId &&
      (!trackChanged || coverId.length === 0 || this.coverLoading || CoverCache.getPixelMap(coverId) !== null)) {
      return;
    }
    this.coverId = coverId;
    const request: number = ++this.artworkRequest;
    this.coverRevision++;
    CoverCache.pin(coverId);
    this.coverLoading = coverId.length > 0 && CoverCache.getPixelMap(coverId) === null;
    if (this.coverLoading) {
      void this.loadArtwork(coverId, request);
    }
  }

  private async loadArtwork(coverId: string, request: number): Promise<void> {
    try {
      await CoverCache.load(coverId);
    } catch (err) {
      Logger.warn('PlaybackPresentation', `cover load failed: ${(err as Error).message}`);
    } finally {
      if (request === this.artworkRequest) {
        this.coverLoading = false;
        this.coverRevision++;
        this.publish();
      }
    }
  }

  static fromSink(phase: PlaySinkPhase): PlaybackPhase {
    if (phase === 'error' || phase === 'playing' || phase === 'paused' || phase === 'loading') {
      return phase;
    }
    return 'idle';
  }
}
