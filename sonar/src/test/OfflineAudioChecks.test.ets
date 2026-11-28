import { describe, expect, it } from '@ohos/hypium';
import { Song } from '../main/ets/sonar/api/SubsonicTypes';
import { OfflineSongCatalog } from '../main/ets/sonar/cache/MediaCacheSnapshot';
import { OfflineAudioChecks } from '../main/ets/sonar/cache/OfflineAudioChecks';

class TestOfflineCatalog implements OfflineSongCatalog {
  revision: number = 0;

  savedSongs(): Song[] { return []; }
  savedPath(id: string): string | null { return id; }
  getOfflineRevision(): number { return this.revision; }
}

export default function offlineAudioChecksTest(): void {
  describe('OfflineAudioChecks', () => {
    it('shares scans until the offline revision or account changes', 0, async () => {
      let scans: number = 0;
      const checks: OfflineAudioChecks = new OfflineAudioChecks((paths: string[]): Promise<boolean[]> => {
        scans++;
        return Promise.resolve(paths.map((path: string): boolean => path.length > 0));
      });
      const catalog: TestOfflineCatalog = new TestOfflineCatalog();
      const first = checks.check(catalog, ['track']);
      expect(checks.check(catalog, ['track']) === first).assertTrue();
      await first;
      await checks.check(catalog, ['track']);
      expect(scans).assertEqual(1);

      catalog.revision++;
      await checks.check(catalog, ['track']);
      await checks.check(new TestOfflineCatalog(), ['track']);
      expect(scans).assertEqual(3);
    });
  });
}
