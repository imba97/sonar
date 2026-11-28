import { SongCache } from '../../cache/SongCache';
import { Logger } from '../../common/Logger';
import { StreamResource } from '../../network/media/StreamResource';
import { AudioRenderSink } from './AudioRenderSink';
import { PlaySinkPhase } from './PlaybackPipelineEvents';

export function keepHealthyStream(opened: string, phase: PlaySinkPhase): boolean {
  return opened.length > 0 && (phase === 'playing' || phase === 'paused');
}

export class PlayerSlot {
  readonly sink: AudioRenderSink = new AudioRenderSink();
  streamResource: StreamResource | null = null;
  localPath: string | null = null;
  durationHint: number = 0;
  private openedServerUrl: string = '';

  async open(positionMs: number, autoPlay: boolean, allowLocal: boolean = true): Promise<void> {
    const stream: StreamResource | null = this.streamResource;
    if (stream === null || !stream.isCurrent()) {
      return;
    }
    this.localPath = allowLocal ? SongCache.resolveLocalPath(stream.songId) : null;
    if (this.localPath !== null) {
      this.openedServerUrl = '';
      await this.sink.openLocalFile((): string => {
        const path: string | null = SongCache.resolveLocalPath(stream.songId);
        if (path === null) {
          throw new Error('Local audio file missing');
        }
        this.localPath = path;
        return path;
      }, positionMs, autoPlay);
    } else {
      if (stream.localOnly) {
        throw new Error('Offline audio file is unavailable');
      }
      const endpoint: string = stream.getEndpoint();
      this.openedServerUrl = endpoint;
      await this.sink.openUrl(stream.resolveUrl(endpoint), positionMs, autoPlay);
    }
  }

  isOnCurrentEndpoint(): boolean {
    const stream: StreamResource | null = this.streamResource;
    if (stream === null || stream.localOnly || this.localPath !== null) {
      return true;
    }
    return this.openedServerUrl === stream.getEndpoint();
  }

  canKeepStreamingOnNetworkChange(): boolean {
    return this.isOnCurrentEndpoint() || keepHealthyStream(this.openedServerUrl, this.sink.getPhase());
  }

  getOpenedServerUrl(): string {
    return this.openedServerUrl;
  }

  getDurationMs(): number {
    const duration: number = this.sink.getDurationMs();
    return duration > 0 ? duration : this.durationHint;
  }

  suspendSource(): Promise<void> {
    this.durationHint = this.getDurationMs();
    return this.sink.stop();
  }

  async removeInvalidCache(error: Error): Promise<void> {
    const resource: StreamResource | null = this.streamResource;
    if (this.localPath === null || resource === null) {
      return;
    }
    const path: string | null = SongCache.resolveLocalPath(resource.songId);
    if (path !== null && SongCache.shouldInvalidateLocalCache(path, error)) {
      try {
        await SongCache.removeEntry(resource.songId);
      } catch (err) {
        Logger.warn('PlayerSlot', `cache removal failed: ${(err as Error).message}`);
      }
    }
  }

  clearStream(): void {
    this.streamResource?.cancelToken.cancel();
    this.streamResource = null;
    this.localPath = null;
    this.openedServerUrl = '';
    this.durationHint = 0;
  }

  release(): Promise<void> {
    this.clearStream();
    this.sink.setListener(null);
    return this.sink.release();
  }
}
