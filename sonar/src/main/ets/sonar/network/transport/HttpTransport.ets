import { util } from '@kit.ArkTS';
import { rcp } from '@kit.RemoteCommunicationKit';
import { AuthStore, EndpointType } from '../../auth/AuthStore';
import { SubsonicApiError } from '../../api/SubsonicTypes';
import { Logger } from '../../common/Logger';
import { SubsonicResponseParser } from '../api/SubsonicResponseParser';
import { EndpointRouter } from '../routing/EndpointRouter';
import { CancelToken } from './CancelToken';
import { getHttpProfileConfig, HttpProfile } from './HttpProfiles';
import { httpApiError, isHttpConnectionFailure, retryHttpRequest, throwIfHttpCancelled } from './HttpRequestRetry';
import { FallbackRequest, RoutedResponse } from './HttpTypes';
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

  static async probeRest(url: string, cancelToken?: CancelToken, endpoint: EndpointType = 'remote'): Promise<void> {
    const text: string = await HttpTransport.executeTextRequest(url, endpoint === 'local' ? 'lanRead' : 'probe',
      cancelToken);
    if (SubsonicResponseParser.parseEnvelope(text).status !== 'ok') {
      throw new SubsonicApiError(-1, 'Invalid Subsonic ping response');
    }
  }

  static async requestWithFallback(req: FallbackRequest): Promise<RoutedResponse<string>> {
    return await HttpTransport.withFallback<string>(req, true,
      (url: string, profile: HttpProfile) => HttpTransport.executeTextRequest(url, profile, req.cancelToken));
  }

  static async requestBufferWithFallback(req: FallbackRequest): Promise<ArrayBuffer> {
    const response: RoutedResponse<ArrayBuffer> = await HttpTransport.withFallback<ArrayBuffer>(req, false,
      (url: string, profile: HttpProfile) => HttpTransport.executeBufferRequest(url, profile, req.cancelToken));
    return response.value;
  }

  private static async withFallback<T>(req: FallbackRequest, switchEndpoint: boolean,
    execute: (url: string, profile: HttpProfile) => Promise<T>): Promise<RoutedResponse<T>> {
    const store: AuthStore = AuthStore.getInstance();
    const auth = store.getCredentials();
    const localUrl: string | undefined = auth?.localServerUrl;
    const preferred: EndpointType = EndpointRouter.getActiveEndpoint();
    const mayFallback: boolean = preferred === 'local' && !req.disableFallback && store.hasLocalServerUrl();
    try {
      throwIfHttpCancelled(req.cancelToken);
      const value: T = await execute(req.buildUrl(preferred), mayFallback ? 'lanRead' : req.profile);
      return { value, endpoint: preferred };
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
      if (switchEndpoint || isHttpConnectionFailure(apiErr)) {
        EndpointRouter.handBackToRemote('request_fallback', localUrl);
      }
      throwIfHttpCancelled(req.cancelToken);
      if (auth !== store.getCredentials()) {
        throw apiErr;
      }
      const value: T = await execute(req.buildUrl('remote'), req.profile);
      return { value, endpoint: 'remote' };
    }
  }

  private static async executeTextRequest(url: string, profile: HttpProfile,
    cancelToken?: CancelToken): Promise<string> {
    return await retryHttpRequest<string>(profile, cancelToken,
      (): Promise<string> => HttpTransport.requestOnceText(url, profile, cancelToken));
  }

  private static async executeBufferRequest(url: string, profile: HttpProfile,
    cancelToken?: CancelToken): Promise<ArrayBuffer> {
    return await retryHttpRequest<ArrayBuffer>(profile, cancelToken,
      (): Promise<ArrayBuffer> => HttpTransport.requestOnceBuffer(url, profile, cancelToken));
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
