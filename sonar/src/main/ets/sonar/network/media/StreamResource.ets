import { EndpointType, SavedAuth } from '../../auth/AuthStore';
import { AuthContext } from '../auth/AuthContext';
import { CancelToken } from '../transport/CancelToken';

export class StreamResource {
  readonly songId: string;
  readonly cancelToken: CancelToken = new CancelToken();
  private readonly auth: SavedAuth;

  constructor(songId: string, auth: SavedAuth) {
    this.songId = songId;
    this.auth = auth;
  }

  isCurrent(): boolean {
    return !this.cancelToken.isCancelled && this.auth === AuthContext.getCredentials();
  }

  getEndpoint(): EndpointType {
    return this.auth.activeEndpoint;
  }

  resolveUrl(endpoint: EndpointType): string {
    return AuthContext.buildMediaUrl('stream', ['id', this.songId], this.auth, endpoint);
  }
}
