import { rcp } from '@kit.RemoteCommunicationKit';
import { SubsonicApiError } from '../../api/SubsonicTypes';
import { Logger } from '../../common/Logger';
import { SubsonicResponseParser } from '../api/SubsonicResponseParser';
import { getHttpProfileConfig, HttpProfile } from './HttpProfiles';
import { httpApiError } from './HttpRequestRetry';
import { StreamRequest } from './HttpTypes';

const RETRYABLE_STREAM_CODES: Set<number> = new Set([
  1007900005, 1007900006, 1007900007, 1007900008, 1007900016,
  1007900018, 1007900028, 1007900052, 1007900055, 1007900056
]);

export function isRetryableStreamError(err: Error): boolean {
  return err instanceof SubsonicApiError &&
    (SubsonicResponseParser.isRetryableError(err) || RETRYABLE_STREAM_CODES.has(err.code));
}

function readHeaderBlock(headers: rcp.ResponseHeaders, counts: Map<string, number>): Record<string, string> {
  const block: Record<string, string> = {};
  for (const name of Object.keys(headers)) {
    const value: string | string[] | undefined = headers[name];
    if (value === undefined) {
      continue;
    }
    const key: string = name.toLowerCase();
    const count: number = Array.isArray(value) ? value.length : 1;
    if (count > (counts.get(key) ?? 0)) {
      block[key] = Array.isArray(value) ? value[count - 1] : value;
    }
    counts.set(key, count);
  }
  return block;
}

export async function streamHttp(opts: StreamRequest): Promise<Record<string, string>> {
  if (opts.cancelToken?.isCancelled) {
    throw new Error('Request cancelled');
  }
  const request = new rcp.Request(opts.url, 'GET', opts.headers ?? { 'accept': '*/*', 'accept-encoding': 'identity' });
  const profileName: HttpProfile = opts.profile ?? 'binaryStream';
  const profile = getHttpProfileConfig(profileName);
  const headerCounts: Map<string, number> = new Map();
  let receivedHeaders: Record<string, string> | undefined;
  let responseStatus: number | undefined;
  let headerBlocks: number = 0;
  let statusCodes: number = 0;
  let receivedBody: boolean = false;
  let timing: rcp.TimeInfo | undefined;
  let handlerError: Error | undefined;
  let finished: boolean = false;
  const checkResponseHeaders = (): void => {
    // RCP can report either callback first. Match the status and headers of the same redirect hop.
    if (finished || handlerError !== undefined || receivedHeaders === undefined ||
      responseStatus !== 200 || headerBlocks !== statusCodes) {
      return;
    }
    try {
      opts.onHeaders?.(receivedHeaders);
    } catch (err) {
      handlerError = err as Error;
      cancel();
    }
  };
  const session = rcp.createSession({
    requestConfiguration: {
      transfer: { timeout: { connectMs: profile.connectTimeoutMs, transferMs: 0, inactivityMs: profile.readTimeoutMs } },
      tracing: {
        httpEventsHandler: {
          onTimeInfo: (info: rcp.TimeInfo): void => { timing = info; },
          onStatusCodeReceive: (status: number): void => {
            responseStatus = status;
            statusCodes++;
            checkResponseHeaders();
          },
          onHeaderReceive: (headers: rcp.ResponseHeaders): void => {
            if (finished || receivedBody || handlerError !== undefined) {
              return;
            }
            // RCP accumulates header values across redirects. Keep the fields from the latest response.
            receivedHeaders = readHeaderBlock(headers, headerCounts);
            headerBlocks++;
            checkResponseHeaders();
          },
          onDataReceive: (chunk: ArrayBuffer): void => {
            if (finished || opts.cancelToken?.isCancelled || handlerError !== undefined ||
              (headerBlocks === statusCodes && responseStatus !== undefined && responseStatus !== 200)) {
              return;
            }
            receivedBody = true;
            try {
              opts.onChunk(chunk);
            } catch (err) {
              handlerError = err as Error;
              cancel();
            }
          }
        }
      }
    }
  });
  // A chunk handler can cancel the request. Wait for the native callback to return.
  const cancel = (): void => {
    setTimeout((): void => {
      if (!finished) {
        try {
          session.cancel(request);
        } catch (err) {
          Logger.warn('HttpTransport', `stream cancel failed: ${(err as Error).message}`);
        }
      }
    }, 0);
  };
  opts.cancelToken?.onCancel(cancel);
  try {
    const response: rcp.Response = await session.fetch(request);
    if (opts.cancelToken?.isCancelled) {
      throw new Error('Request cancelled');
    }
    if (handlerError !== undefined) {
      throw handlerError;
    }
    if (response.statusCode !== 200) {
      throw new SubsonicApiError(response.statusCode, `HTTP ${response.statusCode}`);
    }
    return receivedHeaders ?? readHeaderBlock(response.headers, headerCounts);
  } catch (err) {
    if (handlerError !== undefined) {
      throw handlerError;
    }
    if (opts.cancelToken?.isCancelled || err instanceof SubsonicApiError) {
      throw err as Error;
    }
    // Metadata retries and endpoint fallback use code 0 for network failures.
    throw httpApiError(err as Object, profileName === 'binaryStream', timing);
  } finally {
    finished = true;
    opts.cancelToken?.offCancel(cancel);
    try {
      session.close();
    } catch (err) {
      Logger.warn('HttpTransport', `stream close failed: ${(err as Error).message}`);
    }
  }
}
