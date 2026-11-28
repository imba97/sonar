import { CancelToken } from './CancelToken';
import { HttpProfile } from './HttpProfiles';
import { EndpointType } from '../../auth/AuthStore';

export interface FallbackRequest {
  buildUrl: (endpoint: EndpointType) => string;
  profile: HttpProfile;
  cancelToken?: CancelToken;
  /**
   * 设为 true 时禁用 local→remote 自动 fallback。
   * 用于 scrobble 提交等"非幂等"的写操作：local 即使成功、读响应阶段超时，
   * 如果再 fallback 到 remote 重投，会导致服务端重复写入同一笔 scrobble。
   */
  disableFallback?: boolean;
}

export interface StreamRequest {
  url: string;
  cancelToken?: CancelToken;
  profile?: HttpProfile;
  headers?: Record<string, string>;
  onHeaders?: (headers: Record<string, string>) => void;
  onChunk: (chunk: ArrayBuffer) => void;
}

export interface RoutedResponse<T> {
  value: T;
  endpoint: EndpointType;
}
