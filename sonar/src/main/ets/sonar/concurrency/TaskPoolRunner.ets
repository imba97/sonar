import { taskpool } from '@kit.ArkTS';
import { parseJsonTextConcurrent } from './JsonParseTask';
import { averageBottomBandFromBufferConcurrent } from './PixelAverageTask';
import {
  CachedMediaFile,
  CacheIndexResult,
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
    minimumSize: number
  ): Promise<CacheIndexResult> {
    try {
      const result: Object = await taskpool.execute(loadCacheIndex, directory, extension, minimumSize);
      return result as CacheIndexResult;
    } catch (err) {
      throw TaskPoolRunner.wrapTaskError(err as Object);
    }
  }

  static async writeMediaIndex(directory: string, entries: CachedMediaFile[]): Promise<void> {
    try {
      await taskpool.execute(writeCacheIndex, directory, entries);
    } catch (err) {
      throw TaskPoolRunner.wrapTaskError(err as Object);
    }
  }
}
