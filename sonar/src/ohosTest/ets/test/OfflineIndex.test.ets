import { fileIo } from '@kit.CoreFileKit';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { describe, expect, it } from '@ohos/hypium';
import { CacheFileUtil } from '../../../main/ets/sonar/common/CacheFileUtil';
import { CachedMediaFile } from '../../../main/ets/sonar/concurrency/CacheIndexReconcileTask';
import { TaskPoolRunner } from '../../../main/ets/sonar/concurrency/TaskPoolRunner';

const TRACK_FILE: string = 'a'.repeat(64) + '.mp3';

async function withOfflineDirectory(test: (temporary: string, offline: string) => Promise<void>): Promise<void> {
  const cache: string = abilityDelegatorRegistry.getAbilityDelegator().getAppContext().cacheDir;
  const root: string = `${cache}/offline-index-test-${Date.now()}`;
  const temporary: string = root + '/cache';
  const offline: string = root + '/saved';
  CacheFileUtil.writeBufferAtomic(offline + '/' + TRACK_FILE, new Uint8Array([1, 2, 3]).buffer as ArrayBuffer);
  try {
    await test(temporary, offline);
  } finally {
    fileIo.rmdirSync(root);
  }
}

export default function offlineIndexTest(): void {
  describe('OfflineIndex', () => {
    it('keeps unindexed saved audio beside an explicitly empty index', 0, async (): Promise<void> => {
      await withOfflineDirectory(async (temporary: string, offline: string): Promise<void> => {
        await TaskPoolRunner.writeMediaIndex(temporary, offline, [], []);
        const result = await TaskPoolRunner.loadMediaIndex(temporary, '.mp3', 1, offline);
        expect(result.entries.length).assertEqual(0);
        expect(CacheFileUtil.fileSize(offline + '/' + TRACK_FILE)).assertEqual(3);
      });
    });

    it('keeps saved audio when no index can be recovered', 0, async (): Promise<void> => {
      await withOfflineDirectory(async (temporary: string, offline: string): Promise<void> => {
        let failed: boolean = false;
        try {
          await TaskPoolRunner.loadMediaIndex(temporary, '.mp3', 1, offline);
        } catch (_err) {
          failed = true;
        }
        expect(failed).assertTrue();
        expect(CacheFileUtil.fileSize(offline + '/' + TRACK_FILE)).assertEqual(3);
        expect(CacheFileUtil.fileExists(offline + '/index.json')).assertFalse();
      });
    });

    it('restores a damaged index from its saved copy', 0, async (): Promise<void> => {
      await withOfflineDirectory(async (temporary: string, offline: string): Promise<void> => {
        const entry: CachedMediaFile = { id: 'song', fileName: TRACK_FILE, sizeBytes: 3, keepOffline: true };
        await TaskPoolRunner.writeMediaIndex(temporary, offline, [entry], []);
        CacheFileUtil.writeTextAtomic(offline + '/index.json', '{broken');
        const result = await TaskPoolRunner.loadMediaIndex(temporary, '.mp3', 1, offline);
        expect(result.entries.length).assertEqual(1);
        expect(result.entries[0].id).assertEqual('song');
        expect(CacheFileUtil.fileSize(offline + '/' + TRACK_FILE)).assertEqual(3);
      });
    });
  });
}
