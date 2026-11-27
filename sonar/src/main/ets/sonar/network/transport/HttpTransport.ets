import { http } from '@kit.NetworkKit';
import { AuthStore, EndpointType } from '../../auth/AuthStore';
import { SubsonicApiError } from '../../api/SubsonicTypes';
import { Logger } from '../../common/Logger';
import { SubsonicResponseParser } from '../api/SubsonicResponseParser';
import { EndpointRouter } from '../routing/EndpointRouter';
import { CancelToken } from './CancelToken';
import { getHttpProfileConfig, HttpProfile } from './HttpProfiles';
import { FallbackRequest, StreamRequest } from './HttpTypes';

function AuthStoreHasLocal(): boolean {
  return AuthStore.getInstance().hasLocalServerUrl();
}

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
    const preferred: EndpointType = EndpointRouter.getActiveEndpoint();
    try {
      return await HttpTransport.executeTextRequest(req.buildUrl(preferred), req.profile, req.cancelToken);
    } catch (err) {
      const apiErr: SubsonicApiError = HttpTransport.asApiError(err);
      const canFallback: boolean =
        preferred === 'local' &&
        AuthStoreHasLocal() &&
        !req.disableFallback &&
        SubsonicResponseParser.shouldFallbackFromLocal(apiErr);
      if (!canFallback) {
        throw apiErr;
      }
      Logger.warn('HttpTransport', `local request failed, fallback remote in same promise: ${apiErr.message}`);
      await EndpointRouter.handBackToRemote('request_fallback');
      return await HttpTransport.executeTextRequest(req.buildUrl('remote'), req.profile, req.cancelToken);
    }
  }

  static async requestBufferWithFallback(req: FallbackRequest): Promise<ArrayBuffer> {
    const store: AuthStore = AuthStore.getInstance();
    const auth = store.getCredentials();
    const preferred: EndpointType = EndpointRouter.getActiveEndpoint();
    try {
      return await HttpTransport.executeBufferRequest(req.buildUrl(preferred), req.profile, req.cancelToken);
    } catch (err) {
      HttpTransport.throwIfCancelled(req.cancelToken);
      const apiErr: SubsonicApiError = HttpTransport.asApiError(err);
      const canFallback: boolean =
        preferred === 'local' &&
        auth === store.getCredentials() &&
        store.hasLocalServerUrl() &&
        SubsonicResponseParser.shouldFallbackFromLocal(apiErr);
      if (!canFallback) {
        throw apiErr;
      }
      Logger.warn('HttpTransport', `local buffer failed, fallback remote: ${apiErr.message}`);
      await EndpointRouter.handBackToRemote('request_fallback');
      HttpTransport.throwIfCancelled(req.cancelToken);
      if (auth !== store.getCredentials()) {
        throw apiErr;
      }
      return await HttpTransport.executeBufferRequest(req.buildUrl('remote'), req.profile, req.cancelToken);
    }
  }

  static async stream(opts: StreamRequest): Promise<Record<string, string>> {
    HttpTransport.throwIfCancelled(opts.cancelToken);
    return new Promise<Record<string, string>>((resolve, reject) => {
      const request = http.createHttp();
      let finished: boolean = false;
      let headers: Record<string, string> = {};
      const cancel = (): void => finish(new Error('Request cancelled'));
      const finish = (error?: Error): void => {
        if (finished) {
          return;
        }
        finished = true;
        opts.cancelToken.offCancel(cancel);
        try {
          request.destroy();
        } catch (err) {
          Logger.warn('HttpTransport', `stream destroy failed: ${(err as Error).message}`);
        }
        if (error === undefined) {
          resolve(headers);
        } else {
          reject(error);
        }
      };
      opts.cancelToken.onCancel(cancel);
      try {
        request.on('headersReceive', (header: Object) => {
          if (!finished) {
            headers = {};
            const entries: [string, Object][] = Object.entries(header);
            for (let i: number = 0; i < entries.length; i++) {
              headers[entries[i][0].toLowerCase()] = String(entries[i][1]);
            }
          }
        });
        request.on('dataReceive', (data: ArrayBuffer) => {
          if (!finished) {
            try {
              opts.onChunk(data);
            } catch (err) {
              finish(err as Error);
            }
          }
        });
        const profile = getHttpProfileConfig('binaryStream');
        request.requestInStream(opts.url, {
          method: http.RequestMethod.GET,
          header: { 'Accept': '*/*', 'Accept-Encoding': 'identity' },
          connectTimeout: profile.connectTimeoutMs,
          readTimeout: profile.readTimeoutMs
        }).then((status: number) => {
          if (status === http.ResponseCode.OK) {
            finish();
          } else {
            finish(new Error(`HTTP ${status}`));
          }
        }).catch((err: Error) => finish(err));
      } catch (err) {
        finish(err as Error);
      }
    });
  }

  private static async executeTextRequest(url: string, profile: HttpProfile,
    cancelToken?: CancelToken): Promise<string> {
    const config = getHttpProfileConfig(profile);
    let attempt: number = 1;
    while (true) {
      HttpTransport.throwIfCancelled(cancelToken);
      try {
        return await HttpTransport.requestOnceText(url, profile, cancelToken);
      } catch (err) {
        const apiErr: SubsonicApiError = HttpTransport.asApiError(err);
        if (attempt >= config.maxAttemptsOnSameEndpoint ||
          !SubsonicResponseParser.isRetryableError(apiErr)) {
          throw apiErr;
        }
        Logger.warn('HttpTransport', `retry ${attempt}/${config.maxAttemptsOnSameEndpoint}: ${apiErr.message}`);
        attempt++;
      }
    }
  }

  private static async executeBufferRequest(url: string, profile: HttpProfile,
    cancelToken?: CancelToken): Promise<ArrayBuffer> {
    const config = getHttpProfileConfig(profile);
    let attempt: number = 1;
    while (true) {
      HttpTransport.throwIfCancelled(cancelToken);
      try {
        return await HttpTransport.requestOnceBuffer(url, profile, cancelToken);
      } catch (err) {
        const apiErr: SubsonicApiError = HttpTransport.asApiError(err);
        if (attempt >= config.maxAttemptsOnSameEndpoint ||
          !SubsonicResponseParser.isRetryableError(apiErr)) {
          throw apiErr;
        }
        Logger.warn('HttpTransport', `buffer retry ${attempt}/${config.maxAttemptsOnSameEndpoint}: ${apiErr.message}`);
        attempt++;
      }
    }
  }

  private static async requestOnceText(url: string, profile: HttpProfile,
    cancelToken?: CancelToken): Promise<string> {
    const config = getHttpProfileConfig(profile);
    const req = http.createHttp();
    let unregister: (() => void) | undefined;
    try {
      if (cancelToken !== undefined) {
        unregister = HttpTransport.bindCancel(req, cancelToken);
      }
      const resp = await req.request(url, {
        method: http.RequestMethod.GET,
        header: { 'Accept': 'application/json' },
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: config.connectTimeoutMs,
        readTimeout: config.readTimeoutMs
      });
      if (resp.responseCode !== http.ResponseCode.OK) {
        throw new SubsonicApiError(resp.responseCode, `HTTP ${resp.responseCode}`);
      }
      const text: string = resp.result as string;
      if (profile === 'probe') {
        SubsonicResponseParser.parseEnvelope(text);
      }
      return text;
    } catch (err) {
      if (err instanceof SubsonicApiError) {
        throw err;
      }
      throw new SubsonicApiError(0, (err as Error).message);
    } finally {
      if (unregister !== undefined) {
        unregister();
      }
      req.destroy();
    }
  }

  private static async requestOnceBuffer(url: string, profile: HttpProfile,
    cancelToken?: CancelToken): Promise<ArrayBuffer> {
    const config = getHttpProfileConfig(profile);
    const req = http.createHttp();
    let unregister: (() => void) | undefined;
    try {
      const request = req.request(url, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: config.connectTimeoutMs,
        readTimeout: config.readTimeoutMs
      });
      let resp: http.HttpResponse;
      if (cancelToken === undefined) {
        resp = await request;
      } else {
        const token: CancelToken = cancelToken;
        const cancelled: Promise<http.HttpResponse> = new Promise((_, reject) => {
          const handler = (): void => reject(new Error('Request cancelled'));
          token.onCancel(handler);
          unregister = (): void => token.offCancel(handler);
        });
        resp = await Promise.race([request, cancelled]);
      }
      if (resp.responseCode !== http.ResponseCode.OK) {
        throw new SubsonicApiError(resp.responseCode, `HTTP ${resp.responseCode}`);
      }
      return resp.result as ArrayBuffer;
    } catch (err) {
      if (err instanceof SubsonicApiError) {
        throw err;
      }
      throw new SubsonicApiError(0, (err as Error).message);
    } finally {
      if (unregister !== undefined) {
        unregister();
      }
      req.destroy();
    }
  }

  private static bindCancel(req: http.HttpRequest, cancelToken: CancelToken): () => void {
    const handler = (): void => {
      try {
        req.destroy();
      } catch (_err) {
      }
    };
    cancelToken.onCancel(handler);
    return (): void => {
      cancelToken.offCancel(handler);
    };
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
