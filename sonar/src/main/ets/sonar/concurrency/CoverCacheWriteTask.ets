import { CacheFileUtil } from '../common/CacheFileUtil';

@Concurrent
export function writeCoverCacheFile(path: string, content: ArrayBuffer): void {
  CacheFileUtil.writeBufferAtomic(path, content);
}
