import { SavedAuth } from '../../auth/AuthStore';
import { AuthContext } from '../auth/AuthContext';
import { CancelToken } from '../transport/CancelToken';
import { EndpointRouter } from '../routing/EndpointRouter';

export class StreamResource {
  readonly songId: string;
  readonly localOnly: boolean;
  readonly cancelToken: CancelToken = new CancelToken();
  private readonly auth: SavedAuth;

  constructor(songId: string, auth: SavedAuth, localOnly: boolean = false) {
    this.songId = songId;
    this.auth = auth;
    this.localOnly = localOnly;
  }

  isCurrent(): boolean {
    return !this.cancelToken.isCancelled && this.auth === AuthContext.getCredentials();
  }

  getEndpoint(): string {
    return this.auth.activeEndpoint;
  }

  beginPlaybackTrack(): void {
    EndpointRouter.beginPlaybackTrack(this.auth);
  }

  reportEndpointFailure(endpoint: string, routeVersion: number): void {
    EndpointRouter.recordFailure(this.auth, endpoint, routeVersion, 'stream_failure');
  }

  resolveUrl(endpoint: string): string {
    return AuthContext.buildMediaUrl('stream', ['id', this.songId], this.auth, endpoint);
  }
}
