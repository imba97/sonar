import { fileIo } from '@kit.CoreFileKit';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { describe, expect, it } from '@ohos/hypium';
import { CacheFileUtil } from '../../../main/ets/sonar/common/CacheFileUtil';
import { TaskPoolRunner } from '../../../main/ets/sonar/concurrency/TaskPoolRunner';

export default function coverFileTest(): void {
  describe('CoverFile', () => {
    it('writes artwork without consuming the caller buffer', 0, async (): Promise<void> => {
      const cache: string = abilityDelegatorRegistry.getAbilityDelegator().getAppContext().cacheDir;
      const root: string = `${cache}/cover-file-test-${Date.now()}`;
      const path: string = root + '/cover.jpg';
      const artwork: Uint8Array = new Uint8Array([11, 22, 33]);
      const content: ArrayBuffer = artwork.buffer as ArrayBuffer;
      CacheFileUtil.ensureDir(root);
      try {
        await TaskPoolRunner.writeCover(path, content);
        expect(content.byteLength).assertEqual(3);
        expect(artwork[1]).assertEqual(22);
        expect(CacheFileUtil.fileSize(path)).assertEqual(3);
        const written: ArrayBuffer = new ArrayBuffer(3);
        const file: fileIo.File = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
        try {
          expect(fileIo.readSync(file.fd, written)).assertEqual(3);
          expect(new Uint8Array(written)[1]).assertEqual(22);
        } finally {
          fileIo.closeSync(file);
        }
      } finally {
        fileIo.rmdirSync(root);
      }
    });
  });
}
