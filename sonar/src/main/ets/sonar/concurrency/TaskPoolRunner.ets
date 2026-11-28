import { taskpool } from '@kit.ArkTS';
import { writeCoverCacheFile } from './CoverCacheWriteTask';
import { parseJsonTextConcurrent } from './JsonParseTask';
import { averageBottomBandFromBufferConcurrent } from './PixelAverageTask';
import {
  CachedMediaFile,
  CacheIndexResult,
  checkCachedAudioFiles,
  loadCacheIndex,
  writeCacheIndex
} from './CacheIndexReconcileTask';

export class TaskPoolRunner {
  private static wrapTaskError(err: Object): Error {
    if (err instanceof Error) {
      return err;
    }
    const message: string | undefined = (err as Error)?.message;
    return new Error(typeof message === 'string' && message.length > 0 ? message : String(err));
  }

  static async parseJsonText<T>(text: string): Promise<T> {
    try {
      return await taskpool.execute(parseJsonTextConcurrent, text) as T;
    } catch (err) {
      throw TaskPoolRunner.wrapTaskError(err as Object);
    }
  }

  static async averageBottomBandFromBuffer(
    buffer: ArrayBuffer,
    regionWidth: number,
    bandHeight: number,
    bytesPerPixel: number
  ): Promise<string> {
    try {
      const hex: Object = await taskpool.execute(
        averageBottomBandFromBufferConcurrent,
        buffer,
        regionWidth,
        bandHeight,
        bytesPerPixel
      );
      return hex as string;
    } catch (err) {
      throw TaskPoolRunner.wrapTaskError(err as Object);
    }
  }

  static async loadMediaIndex(
    directory: string,
    extension: string,
    minimumSize: number,
    offlineDirectory: string
  ): Promise<CacheIndexResult> {
    try {
      const result: Object = await taskpool.execute(loadCacheIndex, directory, extension, minimumSize, offlineDirectory);
      return result as CacheIndexResult;
    } catch (err) {
      throw TaskPoolRunner.wrapTaskError(err as Object);
    }
  }

  static async writeMediaIndex(directory: string, offlineDirectory: string, entries: CachedMediaFile[],
    promotions: string[]): Promise<void> {
    try {
      await taskpool.execute(writeCacheIndex, directory, offlineDirectory, entries, promotions);
    } catch (err) {
      throw TaskPoolRunner.wrapTaskError(err as Object);
    }
  }

  static async checkCachedAudioFiles(paths: string[], minimumSize: number): Promise<boolean[]> {
    try {
      return await taskpool.execute(checkCachedAudioFiles, paths, minimumSize) as boolean[];
    } catch (err) {
      throw TaskPoolRunner.wrapTaskError(err as Object);
    }
  }

  static async writeCover(path: string, content: ArrayBuffer): Promise<void> {
    const task: taskpool.Task = new taskpool.Task(writeCoverCacheFile, path, content);
    // The same buffer is used by the player and by the memory fallback.
    task.setTransferList([]);
    try {
      await taskpool.execute(task);
    } catch (err) {
      throw TaskPoolRunner.wrapTaskError(err as Object);
    }
  }
}
