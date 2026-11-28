import { media } from '@kit.MediaKit';
import { Logger } from '../../common/Logger';
import { AudioRenderSource } from './AudioRenderSource';
import { AudioRenderSinkListener, PlaySinkPhase } from './PlaybackPipelineEvents';

export { AudioRenderSinkListener, PlaySinkPhase } from './PlaybackPipelineEvents';

/** Owns one native player per source. Only an unused player can be reused. */
export class AudioRenderSink {
  private listener: AudioRenderSinkListener | null = null;
  private current: AudioRenderSource | null = null;
  private idle: media.AVPlayer | null = null;
  private operations: Promise<void> = Promise.resolve();
  private generation: number = 0;
  private phase: PlaySinkPhase = 'idle';

  setListener(listener: AudioRenderSinkListener | null): void {
    this.listener = listener;
  }

  getPhase(): PlaySinkPhase {
    return this.phase;
  }

  hasSource(): boolean {
    return this.current !== null;
  }

  getPositionMs(): number {
    return this.current?.getPositionMs() ?? 0;
  }

  getResumePositionMs(): number {
    return this.current?.getResumePositionMs() ?? 0;
  }

  getDurationMs(): number {
    return this.current?.getDurationMs() ?? 0;
  }

  initialize(): Promise<void> {
    const generation: number = this.generation;
    return this.enqueue(async (): Promise<void> => {
      if (this.idle !== null || this.current !== null || generation !== this.generation) {
        return;
      }
      const player: media.AVPlayer = await media.createAVPlayer();
      if (generation === this.generation) {
        this.idle = player;
      } else {
        await AudioRenderSink.releasePlayer(player);
      }
    });
  }

  openUrl(url: string, positionMs: number, autoPlay: boolean): Promise<void> {
    return this.open((): string => url, false, positionMs, autoPlay);
  }

  openLocalFile(resolvePath: () => string, positionMs: number, autoPlay: boolean): Promise<void> {
    return this.open(resolvePath, true, positionMs, autoPlay);
  }

  setPlaying(playing: boolean): Promise<void> {
    return this.current?.setPlaying(playing) ?? Promise.resolve();
  }

  seek(positionMs: number): boolean {
    return this.current?.seek(positionMs) ?? false;
  }

  stop(): Promise<void> {
    const generation: number = ++this.generation;
    return this.enqueue(async (): Promise<void> => {
      await this.disposeCurrent();
      if (generation === this.generation) {
        this.setPhase('stopped');
      }
    });
  }

  release(): Promise<void> {
    const generation: number = ++this.generation;
    return this.enqueue(async (): Promise<void> => {
      await this.disposeCurrent();
      const idle: media.AVPlayer | null = this.idle;
      this.idle = null;
      if (idle !== null) {
        await AudioRenderSink.releasePlayer(idle);
      }
      if (generation === this.generation) {
        this.setPhase('idle');
      }
    });
  }

  private open(resolveInput: () => string, local: boolean, positionMs: number, autoPlay: boolean): Promise<void> {
    const generation: number = ++this.generation;
    this.setPhase('loading');
    return this.enqueue(async (): Promise<void> => {
      await this.disposeCurrent();
      if (generation !== this.generation) {
        return;
      }
      try {
        const player: media.AVPlayer = this.idle ?? await media.createAVPlayer();
        this.idle = null;
        if (generation !== this.generation) {
          await AudioRenderSink.releasePlayer(player);
          return;
        }
        const listener: AudioRenderSinkListener = {
          onPhaseChanged: (phase: PlaySinkPhase): void => this.setPhase(phase),
          onPositionChanged: (position: number): void => this.listener?.onPositionChanged(position),
          onSeekCompleted: (position: number): void => this.listener?.onSeekCompleted(position),
          onDurationChanged: (duration: number): void => this.listener?.onDurationChanged(duration),
          onCompleted: (): void => this.listener?.onCompleted(),
          onError: (error: Error): void => this.listener?.onError(error)
        };
        const source: AudioRenderSource = new AudioRenderSource(player, positionMs, autoPlay,
          (): boolean => generation === this.generation, listener);
        this.current = source;
        source.open(resolveInput(), local);
      } catch (err) {
        await this.disposeCurrent();
        if (generation === this.generation) {
          this.phase = 'error';
          throw err as Error;
        }
      }
    });
  }

  private async disposeCurrent(): Promise<void> {
    const source: AudioRenderSource | null = this.current;
    this.current = null;
    await source?.release();
  }

  private enqueue(work: () => Promise<void>): Promise<void> {
    const task: Promise<void> = this.operations.then(work);
    this.operations = task.then((): void => {}, (): void => {});
    return task;
  }

  private setPhase(phase: PlaySinkPhase): void {
    if (phase !== this.phase) {
      this.phase = phase;
      this.listener?.onPhaseChanged(phase);
    }
  }

  static async releasePlayer(player: media.AVPlayer): Promise<void> {
    try {
      if (player.state !== 'released') {
        await player.release();
      }
    } catch (err) {
      Logger.warn('AudioRenderSink', `release failed: ${(err as Error).message}`);
    }
  }
}
