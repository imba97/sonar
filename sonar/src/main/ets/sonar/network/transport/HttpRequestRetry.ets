import { BusinessError } from '@kit.BasicServicesKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { SubsonicApiError } from '../../api/SubsonicTypes';
import { Logger } from '../../common/Logger';
import { SubsonicResponseParser } from '../api/SubsonicResponseParser';
import { CancelToken } from './CancelToken';
import { getHttpProfileConfig, HttpProfile } from './HttpProfiles';

const RCP_DNS_FAILURE: number = 1007900006;
const RCP_CONNECT_FAILURE: number = 1007900007;
const RCP_TIMEOUT: number = 1007900028;

class HttpConnectionFailure extends SubsonicApiError {
  readonly confirmed: boolean;

  constructor(code: number, message: string, confirmed: boolean) {
    super(code, message);
    this.confirmed = confirmed;
  }
}

export function httpApiError(err: Object, preserveNativeCode: boolean = false, timing?: rcp.TimeInfo): SubsonicApiError {
  if (err instanceof SubsonicApiError) {
    return err;
  }
  const native: BusinessError = err as BusinessError;
  const code: number = preserveNativeCode ? native.code : 0;
  const preConnectTimeout: boolean = native.code === RCP_TIMEOUT && timing !== undefined && timing.totalTimeMs > 0 &&
    timing.connectTimeMs === 0 && timing.tlsHandshakeTimeMs === 0 && timing.preTransferTimeMs === 0 &&
    timing.startTransferTimeMs === 0 && timing.redirectTimeMs === 0;
  const confirmed: boolean = native.code === RCP_DNS_FAILURE || native.code === RCP_CONNECT_FAILURE;
  if (confirmed || preConnectTimeout) {
    return new HttpConnectionFailure(code, native.message, confirmed);
  }
  return new SubsonicApiError(code, native.message);
}

export function throwIfHttpCancelled(token?: CancelToken): void {
  if (token?.isCancelled) {
    throw new SubsonicApiError(0, 'Request cancelled');
  }
}

export function isHttpConnectionFailure(err: SubsonicApiError): boolean {
  return err instanceof HttpConnectionFailure;
}

export function canRetryViaAnotherEndpoint(err: SubsonicApiError, write: boolean): boolean {
  if (write) {
    return err instanceof HttpConnectionFailure && err.confirmed;
  }
  return SubsonicResponseParser.isRetryableError(err) || SubsonicResponseParser.isAuthError(err) ||
    err.code === -1 || err.code === 401 || err.code === 403 || err.code === 404;
}

export async function retryHttpRequest<T>(profile: HttpProfile, token: CancelToken | undefined,
  request: () => Promise<T>, tryOnce: boolean = false): Promise<T> {
  const maxAttempts: number = tryOnce ? 1 : getHttpProfileConfig(profile).maxAttemptsOnSameEndpoint;
  let attempt: number = 1;
  while (true) {
    throwIfHttpCancelled(token);
    try {
      return await request();
    } catch (err) {
      throwIfHttpCancelled(token);
      const apiErr: SubsonicApiError = httpApiError(err as Object);
      if (attempt >= maxAttempts || !SubsonicResponseParser.isRetryableError(apiErr)) {
        throw apiErr;
      }
      Logger.warn('HttpTransport', `${profile} retry ${attempt}/${maxAttempts}: ${apiErr.message}`);
      attempt++;
    }
  }
}
