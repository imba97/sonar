import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { SubsonicApiError } from '../../api/SubsonicTypes';
import { Logger } from '../../common/Logger';
import { getHttpProfileConfig } from './HttpProfiles';
import { StreamRequest } from './HttpTypes';

export async function streamHttp(opts: StreamRequest): Promise<Record<string, string>> {
  if (opts.cancelToken.isCancelled) {
    throw new SubsonicApiError(0, 'Request cancelled');
  }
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
