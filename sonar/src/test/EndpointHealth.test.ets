import { describe, expect, it, MockKit } from '@ohos/hypium';
import { SavedAuth } from '../main/ets/sonar/auth/AuthStore';
import { EndpointHealth } from '../main/ets/sonar/network/routing/EndpointHealth';
import { EndpointRouter } from '../main/ets/sonar/network/routing/EndpointRouter';
import { CancelToken } from '../main/ets/sonar/network/transport/CancelToken';
import { HttpTransport } from '../main/ets/sonar/network/transport/HttpTransport';
import { keepHealthyStream } from '../main/ets/sonar/playback/pipeline/PlayerSlot';

const TUNNEL: string = 'https://tunnel.example.test';
const PROXY: string = 'https://proxy.example.test';
const LAN: string = 'http://192.168.1.10:4533';

export default function endpointHealthTest(): void {
  describe('EndpointHealth', () => {
    it('accepts the first authenticated response and cancels slower login probes', 0, async () => {
      const auth: SavedAuth = {
        serverIdentity: TUNNEL, serverUrls: [TUNNEL, PROXY, LAN], activeEndpoint: TUNNEL,
        username: 'test', salt: 'test', token: 'test'
      };
      const mocks: MockKit = new MockKit();
      let cancelled: number = 0;
      try {
        mocks.mockProperty(HttpTransport, 'probeRest', (url: string, token: CancelToken): Promise<void> => {
          if (url.startsWith(PROXY + '/rest/')) {
            return Promise.resolve();
          }
          return new Promise<void>((_resolve, reject): void => {
            token.onCancel((): void => {
              cancelled++;
              reject(new Error('Probe cancelled'));
            });
          });
        });
        expect(await EndpointRouter.findReachable(auth, new CancelToken())).assertEqual(PROXY);
        expect(cancelled).assertEqual(2);
      } finally {
        mocks.clear(HttpTransport);
      }
    });

    it('chooses the fastest usable address regardless of its network type', 0, () => {
      const health: EndpointHealth = new EndpointHealth();
      health.recordFailure(LAN);
      health.recordProbe(TUNNEL, 300);
      health.recordProbe(PROXY, 80);
      expect(health.chooseMeasured([TUNNEL, LAN, PROXY], TUNNEL)).assertEqual(PROXY);
      expect(health.rank([TUNNEL, LAN, PROXY], PROXY).join(',')).assertEqual([PROXY, TUNNEL, LAN].join(','));
    });

    it('keeps the selected address across modest latency changes', 0, () => {
      const health: EndpointHealth = new EndpointHealth();
      health.recordProbe(TUNNEL, 100);
      health.recordProbe(PROXY, 80);
      expect(health.chooseMeasured([TUNNEL, PROXY], TUNNEL)).assertEqual(TUNNEL);
      health.recordProbe(PROXY, 10);
      expect(health.chooseMeasured([TUNNEL, PROXY], TUNNEL)).assertEqual(PROXY);
    });

    it('puts a failed primary behind healthy alternates and forgets scores after a network change', 0, () => {
      const health: EndpointHealth = new EndpointHealth();
      health.recordProbe(PROXY, 200);
      health.recordProbe(LAN, 30);
      health.recordFailure(TUNNEL);
      expect(health.rank([TUNNEL, PROXY, LAN], TUNNEL)[0]).assertEqual(LAN);
      health.clear();
      health.recordFailure(LAN);
      health.recordProbe(TUNNEL, 120);
      health.recordProbe(PROXY, 220);
      expect(health.chooseMeasured([TUNNEL, PROXY, LAN], LAN)).assertEqual(TUNNEL);
    });

    it('keeps a healthy active stream while a faster address becomes available', 0, () => {
      expect(keepHealthyStream(TUNNEL, 'playing')).assertTrue();
      expect(keepHealthyStream(LAN, 'paused')).assertTrue();
      expect(keepHealthyStream(TUNNEL, 'buffering')).assertFalse();
      expect(keepHealthyStream('', 'playing')).assertFalse();
    });
  });
}
