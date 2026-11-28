import { taskpool } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { SubsonicApiError } from '../api/SubsonicTypes';
import { CacheFileUtil } from '../common/CacheFileUtil';
import { SongCacheWriteResult, writeSongCachePart } from '../concurrency/SongCacheWriteTask';
import { CancelToken } from '../network/transport/CancelToken';
import { MIN_CACHED_AUDIO_BYTES, SongCacheLimitError } from './SongCacheTypes';

export class SongCacheWriter {
  private static nextPartId: number = 0;

  static async streamToFile(url: string, finalPath: string, cancelToken: CancelToken, maxBytes: number): Promise<number> {
    if (cancelToken.isCancelled) {
      throw new Error('Download cancelled');
    }
    if (maxBytes < MIN_CACHED_AUDIO_BYTES) {
      throw new SongCacheLimitError();
    }
    const partPath: string = `${finalPath}.${++SongCacheWriter.nextPartId}.part`;
    const cancellation: Int32Array = new Int32Array(new SharedArrayBuffer(Int32Array.BYTES_PER_ELEMENT));
    const cancel = (): void => {
      Atomics.store(cancellation, 0, 1);
    };
    cancelToken.onCancel(cancel);
    try {
      const result: SongCacheWriteResult = await taskpool.execute(
        writeSongCachePart, url, partPath, cancellation, maxBytes) as SongCacheWriteResult;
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
    } finally {
      cancelToken.offCancel(cancel);
    }
  }
}
