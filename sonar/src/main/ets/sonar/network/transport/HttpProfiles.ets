export type HttpProfile = 'json' | 'probe' | 'routeRead' | 'binarySmall' | 'binaryStream' | 'submit';

export interface HttpProfileConfig {
  connectTimeoutMs: number;
  readTimeoutMs: number;
  maxAttemptsOnSameEndpoint: number;
}

const JSON_PROFILE: HttpProfileConfig = {
  connectTimeoutMs: 10000,
  readTimeoutMs: 15000,
  maxAttemptsOnSameEndpoint: 2
};

const PROBE_PROFILE: HttpProfileConfig = {
  connectTimeoutMs: 3000,
  readTimeoutMs: 5000,
  maxAttemptsOnSameEndpoint: 1
};

const ROUTE_READ_PROFILE: HttpProfileConfig = {
  connectTimeoutMs: 3000,
  readTimeoutMs: 5000,
  maxAttemptsOnSameEndpoint: 1
};

const BINARY_SMALL_PROFILE: HttpProfileConfig = {
  connectTimeoutMs: 8000,
  readTimeoutMs: 12000,
  maxAttemptsOnSameEndpoint: 2
};

const BINARY_STREAM_PROFILE: HttpProfileConfig = {
  connectTimeoutMs: 10000,
  readTimeoutMs: 120000,
  maxAttemptsOnSameEndpoint: 1
};

// 用于 scrobble.view submission 这种服务端幂等性不足、客户端重试会导致重复写入的写操作：
// - 只尝试一次（maxAttemptsOnSameEndpoint=1），避免 readTimeout 后重投造成双倍提交
// - 使用较短的 readTimeout（小于 15s 默认 JSON 配置），减小读端慢响应导致的"半提交"窗口
const SUBMIT_PROFILE: HttpProfileConfig = {
  connectTimeoutMs: 8000,
  readTimeoutMs: 8000,
  maxAttemptsOnSameEndpoint: 1
};

export function getHttpProfileConfig(profile: HttpProfile): HttpProfileConfig {
  if (profile === 'json') {
    return JSON_PROFILE;
  }
  if (profile === 'probe') {
    return PROBE_PROFILE;
  }
  if (profile === 'routeRead') {
    return ROUTE_READ_PROFILE;
  }
  if (profile === 'binarySmall') {
    return BINARY_SMALL_PROFILE;
  }
  if (profile === 'submit') {
    return SUBMIT_PROFILE;
  }
  return BINARY_STREAM_PROFILE;
}
