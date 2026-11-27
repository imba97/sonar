import { fileIo } from '@kit.CoreFileKit';
import { CacheFileUtil } from '../common/CacheFileUtil';
import { HttpTransport } from '../network/transport/HttpTransport';
import { CancelToken } from '../network/transport/CancelToken';
import { Logger } from '../common/Logger';
import { MIN_CACHED_AUDIO_BYTES } from './SongCacheTypes';

const WRITE_BUFFER_BYTES: number = 256 * 1024;

export class SongCacheWriter {
  static async streamToFile(url: string, finalPath: string, cancelToken: CancelToken): Promise<number> {
    const partPath: string = `${finalPath}.part`;
    CacheFileUtil.ensureParentDir(partPath);
    let openFile: fileIo.File | null = null;
    try {
      const file: fileIo.File = fileIo.openSync(partPath,
        fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      openFile = file;
      const buffer: Uint8Array = new Uint8Array(WRITE_BUFFER_BYTES);
      let buffered: number = 0;
      let written: number = 0;
      // NetworkKit pushes chunks without backpressure. Batch writes in a fixed-size buffer.
      const flush = (): void => {
        if (buffered === 0) {
          return;
        }
        const count: number = fileIo.writeSync(file.fd, buffer.buffer, { offset: written, length: buffered });
        if (count !== buffered) {
          throw new Error(`Incomplete audio cache write: ${count}/${buffered}`);
        }
        written += count;
        buffered = 0;
      };
      const headers: Record<string, string> = await HttpTransport.stream({
        url: url,
        cancelToken: cancelToken,
        onChunk: (chunk: ArrayBuffer): void => {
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
      if (cancelToken.isCancelled) {
        throw new Error('Download cancelled');
      }
      SongCacheWriter.validateResponse(headers, written + buffered);
      flush();
      fileIo.closeSync(file);
      openFile = null;
      fileIo.renameSync(partPath, finalPath);
      return written;
    } catch (err) {
      if (openFile !== null) {
        try {
          fileIo.closeSync(openFile);
        } catch (closeError) {
          Logger.warn('SongCacheWriter', `close failed: ${(closeError as Error).message}`);
        }
      }
      CacheFileUtil.removeIfExists(partPath);
      throw err as Error;
    }
  }

  private static validateResponse(headers: Record<string, string>, byteCount: number): void {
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
  }
}
