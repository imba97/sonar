import { describe, expect, it } from '@ohos/hypium';
import { LanFailoverCooldown } from '../main/ets/sonar/network/routing/LanFailoverCooldown';
import { LanProbeQualification } from '../main/ets/sonar/network/routing/LanProbeQualification';
import { keepHealthyRemoteSource } from '../main/ets/sonar/playback/pipeline/PlayerSlot';

export default function lanFailoverTest(): void {
  describe('LanFailover', () => {
    it('requires consecutive successful probes before leaving the remote route', 0, () => {
      const qualification: LanProbeQualification = new LanProbeQualification();
      expect(qualification.recordSuccess()).assertFalse();
      qualification.recordFailure();
      expect(qualification.recordSuccess()).assertFalse();
      expect(qualification.recordSuccess()).assertTrue();
    });

    it('keeps only healthy remote sources on LAN promotion', 0, () => {
      expect(keepHealthyRemoteSource('remote', 'local', 'playing')).assertTrue();
      expect(keepHealthyRemoteSource('remote', 'local', 'paused')).assertTrue();
      expect(keepHealthyRemoteSource('remote', 'local', 'buffering')).assertFalse();
      expect(keepHealthyRemoteSource('local', 'remote', 'playing')).assertFalse();
    });

    it('backs off repeated LAN failures and resets after a confirmed read', 0, () => {
      const cooldown: LanFailoverCooldown = new LanFailoverCooldown();
      expect(cooldown.afterFailure()).assertEqual(10000);
      expect(cooldown.afterFailure()).assertEqual(20000);
      expect(cooldown.afterFailure()).assertEqual(40000);
      expect(cooldown.afterFailure()).assertEqual(60000);
      expect(cooldown.afterFailure()).assertEqual(60000);
      cooldown.reset();
      expect(cooldown.afterFailure()).assertEqual(10000);
    });
  });
}
