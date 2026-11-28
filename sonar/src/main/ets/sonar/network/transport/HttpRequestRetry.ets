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

class HttpConnectionFailure extends SubsonicApiError {}

export function httpApiError(err: Object, preserveNativeCode: boolean = false, timing?: rcp.TimeInfo): SubsonicApiError {
  if (err instanceof SubsonicApiError) {
    return err;
  }
  const native: BusinessError = err as BusinessError;
  const code: number = preserveNativeCode ? native.code : 0;
  const preConnectTimeout: boolean = native.code === RCP_TIMEOUT && timing !== undefined && timing.totalTimeMs > 0 &&
    timing.connectTimeMs === 0 && timing.tlsHandshakeTimeMs === 0 && timing.preTransferTimeMs === 0 &&
    timing.startTransferTimeMs === 0 && timing.redirectTimeMs === 0;
  if (native.code === RCP_DNS_FAILURE || native.code === RCP_CONNECT_FAILURE || preConnectTimeout) {
    return new HttpConnectionFailure(code, native.message);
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

export async function retryHttpRequest<T>(profile: HttpProfile, token: CancelToken | undefined,
  request: () => Promise<T>): Promise<T> {
  const config = getHttpProfileConfig(profile);
  let attempt: number = 1;
  while (true) {
    throwIfHttpCancelled(token);
    try {
      return await request();
    } catch (err) {
      throwIfHttpCancelled(token);
      const apiErr: SubsonicApiError = httpApiError(err as Object);
      if (attempt >= config.maxAttemptsOnSameEndpoint || !SubsonicResponseParser.isRetryableError(apiErr)) {
        throw apiErr;
      }
      Logger.warn('HttpTransport', `${profile} retry ${attempt}/${config.maxAttemptsOnSameEndpoint}: ${apiErr.message}`);
      attempt++;
    }
  }
}
