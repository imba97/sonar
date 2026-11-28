import { describe, expect, it } from '@ohos/hypium';
import { LanFailoverCooldown } from '../main/ets/sonar/network/routing/LanFailoverCooldown';

export default function lanFailoverTest(): void {
  describe('LanFailover', () => {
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
