import { CancelToken } from './CancelToken';
import { HttpProfile } from './HttpProfiles';
import { SavedAuth } from '../../auth/AuthStore';

export interface FallbackRequest {
  auth: SavedAuth;
  buildUrl: (endpoint: string) => string;
  profile: HttpProfile;
  cancelToken?: CancelToken;
  /** 写入可能已到达服务器时，禁止通过其他地址重投。 */
  nonIdempotent?: boolean;
}

export interface StreamRequest {
  url: string;
  cancelToken?: CancelToken;
  profile?: HttpProfile;
  headers?: Record<string, string>;
  onHeaders?: (headers: Record<string, string>) => void;
  onChunk: (chunk: ArrayBuffer) => void;
}
