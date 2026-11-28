import { describe, expect, it } from '@ohos/hypium';
import { rcp } from '@kit.RemoteCommunicationKit';
import { SubsonicApiError } from '../main/ets/sonar/api/SubsonicTypes';
import { getHttpProfileConfig, HttpProfile } from '../main/ets/sonar/network/transport/HttpProfiles';
import {
  httpApiError, isHttpConnectionFailure, retryHttpRequest
} from '../main/ets/sonar/network/transport/HttpRequestRetry';

class RcpFailure extends Error {
  readonly code: number;

  constructor(code: number) {
    super('RCP failure');
    this.code = code;
  }
}

async function attemptsFor(error: Object, profile: HttpProfile): Promise<number> {
  let attempts: number = 0;
  try {
    await retryHttpRequest<void>(profile, undefined, (): Promise<void> => {
      attempts++;
      return Promise.reject(error);
    });
  } catch (_err) {
  }
  return attempts;
}

export default function httpRetryTest(): void {
  describe('HttpRetry', () => {
    it('uses one short LAN attempt before remote fallback', 0, async () => {
      const config = getHttpProfileConfig('lanRead');
      expect(config.connectTimeoutMs).assertEqual(1500);
      expect(config.readTimeoutMs).assertEqual(3000);
      expect(await attemptsFor(new RcpFailure(1007900007), 'lanRead')).assertEqual(1);
      expect(await attemptsFor(new RcpFailure(1007900028), 'lanRead')).assertEqual(1);
      expect(await attemptsFor(new SubsonicApiError(503, 'Service unavailable'), 'lanRead')).assertEqual(1);
      expect(await attemptsFor(new RcpFailure(1007900007), 'json')).assertEqual(2);
      expect(await attemptsFor(new RcpFailure(1007900028), 'json')).assertEqual(2);
      expect(await attemptsFor(new RcpFailure(1007900028), 'submit')).assertEqual(1);
    });

    it('distinguishes a connection timeout from a slow response', 0, async () => {
      const beforeConnect: rcp.TimeInfo = {
        nameLookupTimeMs: 10, connectTimeMs: 0, tlsHandshakeTimeMs: 0, preTransferTimeMs: 0,
        startTransferTimeMs: 0, totalTimeMs: 10000, redirectTimeMs: 0
      };
      const timeout: RcpFailure = new RcpFailure(1007900028);
      expect(isHttpConnectionFailure(httpApiError(timeout, false, beforeConnect))).assertTrue();
      beforeConnect.connectTimeMs = 20;
      beforeConnect.preTransferTimeMs = 24;
      expect(isHttpConnectionFailure(httpApiError(timeout, false, beforeConnect))).assertFalse();
      expect(isHttpConnectionFailure(httpApiError(timeout))).assertFalse();
    });
  });
}
