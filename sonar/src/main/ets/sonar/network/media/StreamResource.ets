import { AuthStore, EndpointType, SavedAuth } from '../../auth/AuthStore';
import { AuthContext } from '../auth/AuthContext';
import { CancelToken } from '../transport/CancelToken';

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

  getEndpoint(): EndpointType {
    return this.auth.activeEndpoint;
  }

  getServerUrl(endpoint: EndpointType): string {
    return AuthStore.resolveEndpointUrl(this.auth, endpoint);
  }

  resolveUrl(endpoint: EndpointType): string {
    return AuthContext.buildMediaUrl('stream', ['id', this.songId], this.auth, endpoint);
  }
}
