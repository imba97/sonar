import { util } from '@kit.ArkTS';
import { rcp } from '@kit.RemoteCommunicationKit';
import { AuthStore, EndpointType } from '../../auth/AuthStore';
import { SubsonicApiError } from '../../api/SubsonicTypes';
import { Logger } from '../../common/Logger';
import { SubsonicResponseParser } from '../api/SubsonicResponseParser';
import { EndpointRouter } from '../routing/EndpointRouter';
import { CancelToken } from './CancelToken';
import { getHttpProfileConfig, HttpProfile } from './HttpProfiles';
import { httpApiError, retryHttpRequest, throwIfHttpCancelled } from './HttpRequestRetry';
import { FallbackRequest } from './HttpTypes';
import { streamHttp } from './HttpStreamTransport';

const MAX_JSON_BYTES: number = 5 * 1024 * 1024;

export class HttpTransport {
  static async requestJsonText(url: string, profile: HttpProfile,
    cancelToken?: CancelToken): Promise<string> {
    return await HttpTransport.executeTextRequest(url, profile, cancelToken);
  }

  static async requestBuffer(url: string, profile: HttpProfile = 'binarySmall',
    cancelToken?: CancelToken): Promise<ArrayBuffer> {
    return await HttpTransport.executeBufferRequest(url, profile, cancelToken);
  }

  static async probeRest(url: string, cancelToken?: CancelToken): Promise<void> {
    await HttpTransport.executeTextRequest(url, 'probe', cancelToken);
  }

  static async requestWithFallback(req: FallbackRequest): Promise<string> {
    return await HttpTransport.withFallback<string>(req, true,
      (url: string, skipRetry: boolean) => HttpTransport.executeTextRequest(url, req.profile, req.cancelToken, skipRetry));
  }

  static async requestBufferWithFallback(req: FallbackRequest): Promise<ArrayBuffer> {
    return await HttpTransport.withFallback<ArrayBuffer>(req, false,
      (url: string, skipRetry: boolean) => HttpTransport.executeBufferRequest(url, req.profile, req.cancelToken, skipRetry));
  }

  private static async withFallback<T>(req: FallbackRequest, switchEndpoint: boolean,
    execute: (url: string, skipConnectionRetry: boolean) => Promise<T>): Promise<T> {
    const store: AuthStore = AuthStore.getInstance();
    const auth = store.getCredentials();
    const localUrl: string | undefined = auth?.localServerUrl;
    const preferred: EndpointType = EndpointRouter.getActiveEndpoint();
    const mayFallback: boolean = preferred === 'local' && !req.disableFallback;
    try {
      throwIfHttpCancelled(req.cancelToken);
      return await execute(req.buildUrl(preferred), mayFallback && store.hasLocalServerUrl());
    } catch (err) {
      throwIfHttpCancelled(req.cancelToken);
      const apiErr: SubsonicApiError = httpApiError(err as Object);
      const canFallback: boolean = mayFallback && auth === store.getCredentials() &&
        store.hasLocalServerUrl() &&
        SubsonicResponseParser.shouldFallbackFromLocal(apiErr);
      if (!canFallback) {
        throw apiErr;
      }
      Logger.warn('HttpTransport', `local request failed, fallback remote: ${apiErr.message}`);
      if (switchEndpoint) {
        EndpointRouter.handBackToRemote('request_fallback', localUrl);
      }
      throwIfHttpCancelled(req.cancelToken);
      if (auth !== store.getCredentials()) {
        throw apiErr;
      }
      return await execute(req.buildUrl('remote'), false);
    }
  }

  private static async executeTextRequest(url: string, profile: HttpProfile,
    cancelToken?: CancelToken, skipConnectionRetry: boolean = false): Promise<string> {
    return await retryHttpRequest<string>(profile, cancelToken,
      (): Promise<string> => HttpTransport.requestOnceText(url, profile, cancelToken), skipConnectionRetry);
  }

  private static async executeBufferRequest(url: string, profile: HttpProfile,
    cancelToken?: CancelToken, skipConnectionRetry: boolean = false): Promise<ArrayBuffer> {
    return await retryHttpRequest<ArrayBuffer>(profile, cancelToken,
      (): Promise<ArrayBuffer> => HttpTransport.requestOnceBuffer(url, profile, cancelToken), skipConnectionRetry);
  }

  private static async requestOnceText(url: string, profile: HttpProfile,
    cancelToken?: CancelToken): Promise<string> {
    const decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
    let text: string = '';
    let receivedBytes: number = 0;
    await streamHttp({
      url, profile, cancelToken, headers: { 'accept': 'application/json' },
      onChunk: (chunk: ArrayBuffer): void => {
        receivedBytes += chunk.byteLength;
        if (receivedBytes > MAX_JSON_BYTES) {
          throw new SubsonicApiError(-1, 'Subsonic response exceeds 5 MiB');
        }
        text += decoder.decodeToString(new Uint8Array(chunk), { stream: true });
      }
    });
    text += decoder.decodeToString(new Uint8Array(0));
    if (profile === 'probe') {
      SubsonicResponseParser.parseEnvelope(text);
    }
    return text;
  }

  private static async requestOnceBuffer(url: string, profile: HttpProfile,
    cancelToken?: CancelToken): Promise<ArrayBuffer> {
    throwIfHttpCancelled(cancelToken);
    const config = getHttpProfileConfig(profile);
    const request = new rcp.Request(url, 'GET');
    let timing: rcp.TimeInfo | undefined;
    const session = rcp.createSession({
      requestConfiguration: {
        transfer: { timeout: { connectMs: config.connectTimeoutMs, transferMs: 0, inactivityMs: config.readTimeoutMs } },
        tracing: { httpEventsHandler: { onTimeInfo: (info: rcp.TimeInfo): void => { timing = info; } } }
      }
    });
    const cancel = (): void => {
      try {
        session.cancel(request);
      } catch (err) {
        Logger.warn('HttpTransport', `buffer cancel failed: ${(err as Error).message}`);
      }
    };
    cancelToken?.onCancel(cancel);
    try {
      const response: rcp.Response = await session.fetch(request);
      throwIfHttpCancelled(cancelToken);
      if (response.statusCode !== 200) {
        throw new SubsonicApiError(response.statusCode, `HTTP ${response.statusCode}`);
      }
      return response.body ?? new ArrayBuffer(0);
    } catch (err) {
      throw httpApiError(err as Object, false, timing);
    } finally {
      cancelToken?.offCancel(cancel);
      try {
        session.close();
      } catch (err) {
        Logger.warn('HttpTransport', `buffer close failed: ${(err as Error).message}`);
      }
    }
  }
}
