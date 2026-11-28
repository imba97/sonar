import { fileIo } from '@kit.CoreFileKit';
import { SubsonicApiError } from '../api/SubsonicTypes';
import { MIN_CACHED_AUDIO_BYTES } from '../cache/SongCacheTypes';
import { CacheFileUtil } from '../common/CacheFileUtil';
import { Logger } from '../common/Logger';
import { CancelToken } from '../network/transport/CancelToken';
import { streamHttp } from '../network/transport/HttpStreamTransport';

export interface SongCacheWriteResult {
  written: number;
  exceedsLimit?: boolean;
  errorMessage?: string;
  streamErrorCode?: number;
}

@Concurrent
export async function writeSongCachePart(
  url: string, partPath: string, sharedLimit: BigInt64Array
): Promise<SongCacheWriteResult> {
  const isIdentityEncoding = (headers: Record<string, string>): boolean =>
    (headers['content-encoding'] ?? 'identity').trim().toLowerCase() === 'identity';
  const cancelToken: CancelToken = new CancelToken();
  let declaredBytes: number = 0;
  let buffered: number = 0;
  let written: number = 0;
  let exceedsLimit: boolean = false;
  const checkTransfer = (incomingBytes: number = 0): boolean => {
    const maxBytes: number = Number(Atomics.load(sharedLimit, 0));
    if (maxBytes >= 0 && (maxBytes < MIN_CACHED_AUDIO_BYTES ||
      Math.max(declaredBytes, written + buffered + incomingBytes) > maxBytes)) {
      exceedsLimit = true;
    }
    if (maxBytes < 0 || exceedsLimit) {
      cancelToken.cancel();
    }
    return !cancelToken.isCancelled;
  };
  // Settings changes can invalidate a download while the network is idle.
  const cancelTimer: number = setInterval((): void => { checkTransfer(); }, 80);
  let openFile: fileIo.File | null = null;
  try {
    if (!checkTransfer()) {
      throw new Error('Download cancelled');
    }
    CacheFileUtil.ensureParentDir(partPath);
    const file: fileIo.File = fileIo.openSync(partPath,
      fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    openFile = file;
    const buffer: Uint8Array = new Uint8Array(256 * 1024);
    const flush = (): void => {
      const count: number = fileIo.writeSync(file.fd, buffer.buffer, { offset: written, length: buffered });
      if (count !== buffered) {
        throw new Error(`Incomplete audio cache write: ${count}/${buffered}`);
      }
      written += count;
      buffered = 0;
    };
    const headers: Record<string, string> = await streamHttp({
      url: url,
      cancelToken: cancelToken,
      onHeaders: (received: Record<string, string>): void => {
        if (isIdentityEncoding(received)) {
          const size: number = Number(received['content-length']);
          declaredBytes = Number.isFinite(size) ? size : 0;
        }
        checkTransfer();
      },
      onChunk: (chunk: ArrayBuffer): void => {
        if (!checkTransfer(chunk.byteLength)) {
          return;
        }
        const bytes: Uint8Array = new Uint8Array(chunk);
        let offset: number = 0;
        while (offset < bytes.length) {
          const count: number = Math.min(bytes.length - offset, buffer.length - buffered);
          buffer.set(bytes.subarray(offset, offset + count), buffered);
          buffered += count;
          offset += count;
          if (buffered === buffer.length) {
            flush();
          }
        }
      }
    });
    if (!checkTransfer()) {
      throw new Error('Download cancelled');
    }
    const byteCount: number = written + buffered;
    const contentType: string = (headers['content-type'] ?? '').split(';')[0].trim().toLowerCase();
    if (contentType.startsWith('text/') || contentType === 'application/json' ||
      contentType === 'application/xml' || contentType.endsWith('+json') || contentType.endsWith('+xml')) {
      throw new Error(`Unexpected audio response type: ${contentType}`);
    }
    const length: string | undefined = headers['content-length'];
    if (length !== undefined && isIdentityEncoding(headers) && Number(length) !== byteCount) {
      throw new Error(`Incomplete audio response: ${byteCount}/${length}`);
    }
    if (byteCount < MIN_CACHED_AUDIO_BYTES) {
      throw new Error(`Audio response too small: ${byteCount} bytes`);
    }
    if (buffered > 0) {
      flush();
    }
    fileIo.closeSync(file);
    openFile = null;
    return { written: written };
  } catch (err) {
    const error: Error = err as Error;
    if (exceedsLimit) {
      return { written: 0, exceedsLimit: true };
    }
    const result: SongCacheWriteResult = { written: 0, errorMessage: error.message };
    if (error instanceof SubsonicApiError) {
      result.streamErrorCode = error.code;
    }
    return result;
  } finally {
    clearInterval(cancelTimer);
    if (openFile !== null) {
      try {
        fileIo.closeSync(openFile);
      } catch (err) {
        Logger.warn('SongCacheWriter', `close failed: ${(err as Error).message}`);
      }
    }
  }
}
