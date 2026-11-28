import { EndpointType } from '../../auth/AuthStore';
import { SongCache } from '../../cache/SongCache';
import { Logger } from '../../common/Logger';
import { StreamResource } from '../../network/media/StreamResource';
import { AudioRenderSink } from './AudioRenderSink';
import { PlaySinkPhase } from './PlaybackPipelineEvents';

export function keepHealthyRemoteSource(opened: EndpointType | null, preferred: EndpointType | undefined,
  phase: PlaySinkPhase): boolean {
  return opened === 'remote' && preferred === 'local' && (phase === 'playing' || phase === 'paused');
}

export class PlayerSlot {
  readonly sink: AudioRenderSink = new AudioRenderSink();
  streamResource: StreamResource | null = null;
  localPath: string | null = null;
  durationHint: number = 0;
  private openedEndpoint: EndpointType | null = null;
  private openedServerUrl: string = '';

  async open(positionMs: number, autoPlay: boolean, allowLocal: boolean = true): Promise<void> {
    const stream: StreamResource | null = this.streamResource;
    if (stream === null || !stream.isCurrent()) {
      return;
    }
    this.localPath = allowLocal ? SongCache.resolveLocalPath(stream.songId) : null;
    if (this.localPath !== null) {
      this.openedEndpoint = null;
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
      const endpoint: EndpointType = stream.getEndpoint();
      this.openedEndpoint = endpoint;
      this.openedServerUrl = stream.getServerUrl(endpoint);
      await this.sink.openUrl(stream.resolveUrl(endpoint), positionMs, autoPlay);
    }
  }

  isOnCurrentEndpoint(): boolean {
    const stream: StreamResource | null = this.streamResource;
    if (stream === null || stream.localOnly || this.localPath !== null) {
      return true;
    }
    const endpoint: EndpointType = stream.getEndpoint();
    return this.openedEndpoint === endpoint && this.openedServerUrl === stream.getServerUrl(endpoint);
  }

  isStreamingFrom(endpoint: EndpointType): boolean {
    return this.openedEndpoint === endpoint;
  }

  canKeepStreamingOnNetworkChange(): boolean {
    return this.isOnCurrentEndpoint() ||
      keepHealthyRemoteSource(this.openedEndpoint, this.streamResource?.getEndpoint(), this.sink.getPhase());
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
    this.openedEndpoint = null;
    this.openedServerUrl = '';
    this.durationHint = 0;
  }

  release(): Promise<void> {
    this.clearStream();
    this.sink.setListener(null);
    return this.sink.release();
  }
}
