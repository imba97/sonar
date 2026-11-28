import { util } from '@kit.ArkTS';
import { rcp } from '@kit.RemoteCommunicationKit';
import { AuthStore, EndpointType } from '../../auth/AuthStore';
import { SubsonicApiError } from '../../api/SubsonicTypes';
import { Logger } from '../../common/Logger';
import { SubsonicResponseParser } from '../api/SubsonicResponseParser';
import { EndpointRouter } from '../routing/EndpointRouter';
import { CancelToken } from './CancelToken';
import { getHttpProfileConfig, HttpProfile } from './HttpProfiles';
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
      (url: string) => HttpTransport.executeTextRequest(url, req.profile, req.cancelToken));
  }

  static async requestBufferWithFallback(req: FallbackRequest): Promise<ArrayBuffer> {
    return await HttpTransport.withFallback<ArrayBuffer>(req, false,
      (url: string) => HttpTransport.executeBufferRequest(url, req.profile, req.cancelToken));
  }

  private static async withFallback<T>(req: FallbackRequest, switchEndpoint: boolean,
    execute: (url: string) => Promise<T>): Promise<T> {
    const store: AuthStore = AuthStore.getInstance();
    const auth = store.getCredentials();
    const preferred: EndpointType = EndpointRouter.getActiveEndpoint();
    try {
      HttpTransport.throwIfCancelled(req.cancelToken);
      return await execute(req.buildUrl(preferred));
    } catch (err) {
      HttpTransport.throwIfCancelled(req.cancelToken);
      const apiErr: SubsonicApiError = HttpTransport.asApiError(err);
      const canFallback: boolean =
        preferred === 'local' &&
        !req.disableFallback &&
        auth === store.getCredentials() &&
        store.hasLocalServerUrl() &&
        SubsonicResponseParser.shouldFallbackFromLocal(apiErr);
      if (!canFallback) {
        throw apiErr;
      }
      Logger.warn('HttpTransport', `local request failed, fallback remote: ${apiErr.message}`);
      if (switchEndpoint) {
        EndpointRouter.handBackToRemote('request_fallback');
      }
      HttpTransport.throwIfCancelled(req.cancelToken);
      if (auth !== store.getCredentials()) {
        throw apiErr;
      }
      return await execute(req.buildUrl('remote'));
    }
  }

  private static async executeTextRequest(url: string, profile: HttpProfile,
    cancelToken?: CancelToken): Promise<string> {
    return await HttpTransport.executeWithRetries<string>(profile, cancelToken,
      (): Promise<string> => HttpTransport.requestOnceText(url, profile, cancelToken));
  }

  private static async executeBufferRequest(url: string, profile: HttpProfile,
    cancelToken?: CancelToken): Promise<ArrayBuffer> {
    return await HttpTransport.executeWithRetries<ArrayBuffer>(profile, cancelToken,
      (): Promise<ArrayBuffer> => HttpTransport.requestOnceBuffer(url, profile, cancelToken));
  }

  private static async executeWithRetries<T>(profile: HttpProfile, cancelToken: CancelToken | undefined,
    request: () => Promise<T>): Promise<T> {
    const config = getHttpProfileConfig(profile);
    let attempt: number = 1;
    while (true) {
      HttpTransport.throwIfCancelled(cancelToken);
      try {
        return await request();
      } catch (err) {
        HttpTransport.throwIfCancelled(cancelToken);
        const apiErr: SubsonicApiError = HttpTransport.asApiError(err);
        if (attempt >= config.maxAttemptsOnSameEndpoint ||
          !SubsonicResponseParser.isRetryableError(apiErr)) {
          throw apiErr;
        }
        Logger.warn('HttpTransport', `${profile} retry ${attempt}/${config.maxAttemptsOnSameEndpoint}: ${apiErr.message}`);
        attempt++;
      }
    }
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
    HttpTransport.throwIfCancelled(cancelToken);
    const config = getHttpProfileConfig(profile);
    const request = new rcp.Request(url, 'GET');
    const session = rcp.createSession({
      requestConfiguration: {
        transfer: { timeout: { connectMs: config.connectTimeoutMs, transferMs: 0, inactivityMs: config.readTimeoutMs } }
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
      HttpTransport.throwIfCancelled(cancelToken);
      if (response.statusCode !== 200) {
        throw new SubsonicApiError(response.statusCode, `HTTP ${response.statusCode}`);
      }
      return response.body ?? new ArrayBuffer(0);
    } finally {
      cancelToken?.offCancel(cancel);
      try {
        session.close();
      } catch (err) {
        Logger.warn('HttpTransport', `buffer close failed: ${(err as Error).message}`);
      }
    }
  }

  private static throwIfCancelled(cancelToken?: CancelToken): void {
    if (cancelToken !== undefined && cancelToken.isCancelled) {
      throw new SubsonicApiError(0, 'Request cancelled');
    }
  }

  private static asApiError(err: Object): SubsonicApiError {
    if (err instanceof SubsonicApiError) {
      return err;
    }
    return new SubsonicApiError(0, (err as Error).message);
  }
}
