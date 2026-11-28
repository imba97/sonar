import { EndpointType } from '../../auth/AuthStore';
import { SongCache } from '../../cache/SongCache';
import { Logger } from '../../common/Logger';
import { StreamResource } from '../../network/media/StreamResource';
import { AudioRenderSink } from './AudioRenderSink';

export class PlayerSlot {
  readonly sink: AudioRenderSink = new AudioRenderSink();
  streamResource: StreamResource | null = null;
  localPath: string | null = null;
  durationHint: number = 0;
  private openedEndpoint: EndpointType | null = null;

  async open(positionMs: number, autoPlay: boolean, allowLocal: boolean = true): Promise<void> {
    const stream: StreamResource | null = this.streamResource;
    if (stream === null || !stream.isCurrent()) {
      return;
    }
    this.localPath = allowLocal ? SongCache.resolveLocalPath(stream.songId) : null;
    if (this.localPath !== null) {
      this.openedEndpoint = null;
      await this.sink.openLocalFile(this.localPath, positionMs, autoPlay);
    } else {
      const endpoint: EndpointType = stream.getEndpoint();
      this.openedEndpoint = endpoint;
      await this.sink.openUrl(stream.resolveUrl(endpoint), positionMs, autoPlay);
    }
  }

  isOnCurrentEndpoint(): boolean {
    return this.localPath !== null || this.openedEndpoint === this.streamResource?.getEndpoint();
  }

  isStreamingFrom(endpoint: EndpointType): boolean {
    return this.openedEndpoint === endpoint;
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
    const path: string | null = this.localPath;
    const resource: StreamResource | null = this.streamResource;
    if (path !== null && resource !== null && SongCache.shouldInvalidateLocalCache(path, error)) {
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
    this.durationHint = 0;
  }

  release(): Promise<void> {
    this.clearStream();
    this.sink.setListener(null);
    return this.sink.release();
  }
}
