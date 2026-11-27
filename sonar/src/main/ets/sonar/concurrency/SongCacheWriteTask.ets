import { fileIo } from '@kit.CoreFileKit';
import { SubsonicApiError } from '../api/SubsonicTypes';
import { MIN_CACHED_AUDIO_BYTES } from '../cache/SongCacheTypes';
import { CacheFileUtil } from '../common/CacheFileUtil';
import { Logger } from '../common/Logger';
import { CancelToken } from '../network/transport/CancelToken';
import { streamHttp } from '../network/transport/HttpStreamTransport';

export interface SongCacheWriteResult {
  written: number;
  errorMessage?: string;
  streamErrorCode?: number;
}

@Concurrent
export async function writeSongCachePart(
  url: string, partPath: string, cancellation: Int32Array
): Promise<SongCacheWriteResult> {
  const cancelToken: CancelToken = new CancelToken();
  const cancelIfRequested = (): void => {
    if (Atomics.load(cancellation, 0) !== 0) {
      cancelToken.cancel();
    }
  };
  // Check the shared flag while the network is idle between chunks.
  const cancelTimer: number = setInterval(cancelIfRequested, 80);
  let openFile: fileIo.File | null = null;
  try {
    cancelIfRequested();
    if (cancelToken.isCancelled) {
      throw new Error('Download cancelled');
    }
    CacheFileUtil.ensureParentDir(partPath);
    const file: fileIo.File = fileIo.openSync(partPath,
      fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    openFile = file;
    const buffer: Uint8Array = new Uint8Array(256 * 1024);
    let buffered: number = 0;
    let written: number = 0;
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
      onChunk: (chunk: ArrayBuffer): void => {
        cancelIfRequested();
        if (cancelToken.isCancelled) {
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
    cancelIfRequested();
    if (cancelToken.isCancelled) {
      throw new Error('Download cancelled');
    }
    const byteCount: number = written + buffered;
    const contentType: string = (headers['content-type'] ?? '').split(';')[0].trim().toLowerCase();
    if (contentType.startsWith('text/') || contentType === 'application/json' ||
      contentType === 'application/xml' || contentType.endsWith('+json') || contentType.endsWith('+xml')) {
      throw new Error(`Unexpected audio response type: ${contentType}`);
    }
    const length: string | undefined = headers['content-length'];
    const encoding: string = (headers['content-encoding'] ?? 'identity').trim().toLowerCase();
    if (length !== undefined && encoding === 'identity' && Number(length) !== byteCount) {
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
