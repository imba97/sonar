import { taskpool } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { SubsonicApiError } from '../api/SubsonicTypes';
import { EndpointType, SavedAuth } from '../auth/AuthStore';
import { CacheFileUtil } from '../common/CacheFileUtil';
import { Logger } from '../common/Logger';
import { SongCacheWriteResult, writeSongCachePart } from '../concurrency/SongCacheWriteTask';
import { AuthContext } from '../network/auth/AuthContext';
import { CancelToken } from '../network/transport/CancelToken';
import { isRetryableStreamError } from '../network/transport/HttpStreamTransport';
import { SongCacheLimitError, SongDownloadOutcome } from './SongCacheTypes';

const MAX_DOWNLOAD_ATTEMPTS: number = 2;

export class SongCacheTransferControl {
  readonly sharedLimit: BigInt64Array = new BigInt64Array(new SharedArrayBuffer(BigInt64Array.BYTES_PER_ELEMENT));

  constructor(bytes: number) {
    this.updateLimit(bytes);
  }

  updateLimit(bytes: number): void {
    // A negative limit signals cancellation. Later settings changes must preserve that signal.
    if (Number(Atomics.load(this.sharedLimit, 0)) >= 0) {
      Atomics.store(this.sharedLimit, 0, BigInt(bytes));
    }
  }

  cancel(): void {
    Atomics.store(this.sharedLimit, 0, BigInt(-1));
  }
}

export class SongCacheWriter {
  private static nextPartId: number = 0;

  static async download(auth: SavedAuth, id: string, path: string, token: CancelToken,
    control: SongCacheTransferControl, canContinue: () => boolean): Promise<number | SongDownloadOutcome> {
    let endpoint: EndpointType = auth.activeEndpoint;
    const cancel = (): void => control.cancel();
    token.onCancel(cancel);
    try {
      for (let attempt: number = 1; attempt <= MAX_DOWNLOAD_ATTEMPTS && canContinue(); attempt++) {
        try {
          const url: string = AuthContext.buildMediaUrl('stream', ['id', id], auth, endpoint);
          return await SongCacheWriter.streamToFile(url, path, token, control.sharedLimit);
        } catch (err) {
          if (!canContinue()) {
            return 'cancelled';
          }
          const error: Error = err as Error;
          if (error instanceof SongCacheLimitError) {
            return 'cacheFull';
          }
          Logger.warn('SongCache', `download ${id} via ${endpoint} failed: ${error.message}`);
          if (!isRetryableStreamError(error)) {
            return 'failed';
          }
          endpoint = 'remote';
        }
      }
      return canContinue() ? 'failed' : 'cancelled';
    } finally {
      token.offCancel(cancel);
    }
  }

  private static async streamToFile(url: string, finalPath: string, cancelToken: CancelToken,
    sharedLimit: BigInt64Array): Promise<number> {
    const partPath: string = `${finalPath}.${++SongCacheWriter.nextPartId}.part`;
    try {
      const result: SongCacheWriteResult = await taskpool.execute(
        writeSongCachePart, url, partPath, sharedLimit) as SongCacheWriteResult;
      if (cancelToken.isCancelled) {
        throw new Error('Download cancelled');
      }
      if (result.exceedsLimit) {
        throw new SongCacheLimitError();
      }
      if (result.streamErrorCode !== undefined) {
        throw new SubsonicApiError(result.streamErrorCode, result.errorMessage ?? 'Audio stream failed');
      }
      if (result.errorMessage !== undefined) {
        throw new Error(result.errorMessage);
      }
      fileIo.renameSync(partPath, finalPath);
      return result.written;
    } catch (err) {
      CacheFileUtil.removeIfExists(partPath);
      throw err as Error;
    }
  }
}
