import { taskpool } from '@kit.ArkTS';
import { parseJsonTextConcurrent } from './JsonParseTask';
import { averageBottomBandFromBufferConcurrent } from './PixelAverageTask';
import {
  CacheDiskFile,
  CacheIndexResult,
  reconcileCacheIndex
} from './CacheIndexReconcileTask';
import { parseSubsonicEnvelopeConcurrent } from './SubsonicParseTask';

export class TaskPoolRunner {
  private static wrapTaskError(err: Object): Error {
    if (err instanceof Error) {
      return err;
    }
    return new Error(String(err));
  }

  static async parseJsonText<T>(text: string): Promise<T> {
    try {
      const serialized: Object = await taskpool.execute(parseJsonTextConcurrent, text);
      return JSON.parse(serialized as string) as T;
    } catch (err) {
      throw TaskPoolRunner.wrapTaskError(err as Object);
    }
  }

  static async parseSubsonicEnvelopeJson<T>(text: string): Promise<T> {
    try {
      const serialized: Object = await taskpool.execute(parseSubsonicEnvelopeConcurrent, text);
      return JSON.parse(serialized as string) as T;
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

  static async reconcileMediaIndex(
    indexText: string,
    files: CacheDiskFile[],
    minimumSize: number
  ): Promise<CacheIndexResult> {
    try {
      const result: Object = await taskpool.execute(reconcileCacheIndex, indexText, files, minimumSize);
      return result as CacheIndexResult;
    } catch (err) {
      throw TaskPoolRunner.wrapTaskError(err as Object);
    }
  }
}
