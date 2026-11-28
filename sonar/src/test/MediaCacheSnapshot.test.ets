import { describe, expect, it } from '@ohos/hypium';
import { Song } from '../main/ets/sonar/api/SubsonicTypes';
import { OfflineSave, mediaCacheSnapshot } from '../main/ets/sonar/cache/MediaCacheSnapshot';
import { CachedMediaFile } from '../main/ets/sonar/concurrency/CacheIndexReconcileTask';

function pendingSave(id: string, promoteAudio: boolean): OfflineSave {
  const song: Song = { id, title: id, artist: '', album: '', parent: '', duration: 12, size: 8192, isDir: false };
  return {
    song,
    fileName: id + '.mp3',
    promoteAudio,
    completion: Promise.resolve(true),
    settle: (_saved: boolean): void => {}
  };
}

export default function mediaCacheSnapshotTest(): void {
  describe('MediaCacheSnapshot', () => {
    it('appends only newly saved songs after existing entries', 0, () => {
      const entries: CachedMediaFile[] = [
        { id: 'promoted', fileName: 'promoted.mp3', sizeBytes: 8192 },
        { id: 'older', fileName: 'older.mp3', sizeBytes: 8192, keepOffline: true },
        { id: 'cached', fileName: 'cached.mp3', sizeBytes: 8192 },
        { id: 'newer', fileName: 'newer.mp3', sizeBytes: 8192, keepOffline: true }
      ];
      const pending: Map<string, OfflineSave> = new Map<string, OfflineSave>();
      pending.set('promoted', pendingSave('promoted', true));
      pending.set('older', pendingSave('older', false));

      const snapshot = mediaCacheSnapshot(entries, pending);

      expect(snapshot.entries.map((entry: CachedMediaFile): string => entry.id).join(','))
        .assertEqual('older,cached,newer,promoted');
      expect(snapshot.promotions.join(',')).assertEqual('promoted.mp3');
      expect(entries[0].keepOffline === true).assertFalse();
      expect(snapshot.entries[3].keepOffline === true).assertTrue();
    });
  });
}
