import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';

const FILE_NOT_FOUND: number = 13900002;

export class CacheFileUtil {
  static fileExists(path: string): boolean {
    try {
      return fileIo.accessSync(path);
    } catch (_err) {
      return false;
    }
  }

  static fileSize(path: string): number {
    try {
      return fileIo.statSync(path).size;
    } catch (_err) {
      return 0;
    }
  }

  static ensureDir(path: string): void {
    try {
      fileIo.mkdirSync(path, true);
    } catch (_err) {
    }
  }

  static ensureParentDir(path: string): void {
    const slash: number = path.lastIndexOf('/');
    if (slash > 0) {
      CacheFileUtil.ensureDir(path.slice(0, slash));
    }
  }

  static removeIfExists(path: string): boolean {
    try {
      fileIo.unlinkSync(path);
      return true;
    } catch (err) {
      return (err as BusinessError).code === FILE_NOT_FOUND;
    }
  }

  static readTextFile(path: string): string | null {
    try {
      return fileIo.readTextSync(path);
    } catch (_err) {
      return null;
    }
  }

  static readTextIfExists(path: string): string | null {
    try {
      return fileIo.readTextSync(path);
    } catch (err) {
      if ((err as BusinessError).code === FILE_NOT_FOUND) {
        return null;
      }
      throw err as Error;
    }
  }

  static writeTextAtomic(path: string, text: string): void {
    const encoded: ArrayBuffer = text.length === 0 ? new ArrayBuffer(0) :
      new util.TextEncoder().encodeInto(text).buffer as ArrayBuffer;
    CacheFileUtil.writeAtomic(path, path + '.tmp', encoded);
  }

  static writeBufferAtomic(path: string, content: ArrayBuffer): void {
    CacheFileUtil.writeAtomic(path, path + '.part', content);
  }

  private static writeAtomic(path: string, temporaryPath: string, content: ArrayBuffer): void {
    CacheFileUtil.ensureParentDir(path);
    try {
      const file: fileIo.File = fileIo.openSync(temporaryPath,
        fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      try {
        if (fileIo.writeSync(file.fd, content) !== content.byteLength) {
          throw new Error('Incomplete cache write');
        }
      } finally {
        fileIo.closeSync(file);
      }
      fileIo.renameSync(temporaryPath, path);
    } catch (err) {
      CacheFileUtil.removeIfExists(temporaryPath);
      throw err as Error;
    }
  }
}
