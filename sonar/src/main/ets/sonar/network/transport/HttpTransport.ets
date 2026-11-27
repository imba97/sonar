import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AuthStore, EndpointType } from '../../auth/AuthStore';
import { SubsonicApiError } from '../../api/SubsonicTypes';
import { Logger } from '../../common/Logger';
import { SubsonicResponseParser } from '../api/SubsonicResponseParser';
import { EndpointRouter } from '../routing/EndpointRouter';
import { CancelToken } from './CancelToken';
import { getHttpProfileConfig, HttpProfile } from './HttpProfiles';
import { FallbackRequest, StreamRequest } from './HttpTypes';

// NetworkKit errors for DNS, connection, malformed or interrupted transfers, and timeouts.
const RETRYABLE_STREAM_CODES: Set<number> = new Set([
  2300005, 2300006, 2300007, 2300008, 2300016, 2300018, 2300028, 2300052, 2300055, 2300056
]);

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

  static isRetryableStreamError(err: Error): boolean {
    return err instanceof SubsonicApiError &&
      (SubsonicResponseParser.isRetryableError(err) || RETRYABLE_STREAM_CODES.has(err.code));
  }

  static async stream(opts: StreamRequest): Promise<Record<string, string>> {
    HttpTransport.throwIfCancelled(opts.cancelToken);
    return new Promise<Record<string, string>>((resolve, reject) => {
      const request = http.createHttp();
      let finished: boolean = false;
      let headers: Record<string, string> = {};
      const cancel = (): void => finish(new Error('Request cancelled'));
      const finish = (error?: Error | SubsonicApiError): void => {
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
            finish(new SubsonicApiError(status, `HTTP ${status}`));
          }
        }, (err: BusinessError) => finish(new SubsonicApiError(err.code, err.message)));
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
        HttpTransport.throwIfCancelled(cancelToken);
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
        HttpTransport.throwIfCancelled(cancelToken);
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
    const response: http.HttpResponse = await HttpTransport.requestOnce(url, {
      method: http.RequestMethod.GET,
      header: { 'Accept': 'application/json' },
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: config.connectTimeoutMs,
      readTimeout: config.readTimeoutMs
    }, cancelToken);
    const text: string = response.result as string;
    if (profile === 'probe') {
      SubsonicResponseParser.parseEnvelope(text);
    }
    return text;
  }

  private static async requestOnceBuffer(url: string, profile: HttpProfile,
    cancelToken?: CancelToken): Promise<ArrayBuffer> {
    const config = getHttpProfileConfig(profile);
    const response: http.HttpResponse = await HttpTransport.requestOnce(url, {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      connectTimeout: config.connectTimeoutMs,
      readTimeout: config.readTimeoutMs
    }, cancelToken);
    return response.result as ArrayBuffer;
  }

  private static async requestOnce(url: string, options: http.HttpRequestOptions,
    cancelToken?: CancelToken): Promise<http.HttpResponse> {
    HttpTransport.throwIfCancelled(cancelToken);
    const request = http.createHttp();
    let unregister: (() => void) | undefined;
    try {
      const result: Promise<http.HttpResponse> = request.request(url, options);
      let response: http.HttpResponse;
      if (cancelToken === undefined) {
        response = await result;
      } else {
        const token: CancelToken = cancelToken;
        const cancelled: Promise<http.HttpResponse> = new Promise((_, reject) => {
          const handler = (): void => reject(new SubsonicApiError(0, 'Request cancelled'));
          token.onCancel(handler);
          unregister = (): void => token.offCancel(handler);
        });
        response = await Promise.race([result, cancelled]);
      }
      HttpTransport.throwIfCancelled(cancelToken);
      if (response.responseCode !== http.ResponseCode.OK) {
        throw new SubsonicApiError(response.responseCode, `HTTP ${response.responseCode}`);
      }
      return response;
    } catch (err) {
      throw HttpTransport.asApiError(err as Object);
    } finally {
      unregister?.();
      try {
        request.destroy();
      } catch (err) {
        Logger.warn('HttpTransport', `destroy failed: ${(err as Error).message}`);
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
