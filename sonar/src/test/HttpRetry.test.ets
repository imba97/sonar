import { describe, expect, it } from '@ohos/hypium';
import { rcp } from '@kit.RemoteCommunicationKit';
import { SubsonicApiError } from '../main/ets/sonar/api/SubsonicTypes';
import { httpApiError, retryHttpRequest } from '../main/ets/sonar/network/transport/HttpRequestRetry';

class RcpFailure extends Error {
  readonly code: number;

  constructor(code: number) {
    super('RCP failure');
    this.code = code;
  }
}

async function attemptsFor(error: Object, skipConnectionRetry: boolean): Promise<number> {
  let attempts: number = 0;
  try {
    await retryHttpRequest<void>('json', undefined, (): Promise<void> => {
      attempts++;
      return Promise.reject(error);
    }, skipConnectionRetry);
  } catch (_err) {
  }
  return attempts;
}

export default function httpRetryTest(): void {
  describe('HttpRetry', () => {
    it('skips a second LAN connection attempt when remote fallback is available', 0, async () => {
      expect(await attemptsFor(new RcpFailure(1007900006), true)).assertEqual(1);
      expect(await attemptsFor(new RcpFailure(1007900007), true)).assertEqual(1);
      expect(await attemptsFor(new RcpFailure(1007900007), false)).assertEqual(2);
    });

    it('distinguishes a connection timeout from a slow response', 0, async () => {
      const beforeConnect: rcp.TimeInfo = {
        nameLookupTimeMs: 10, connectTimeMs: 0, tlsHandshakeTimeMs: 0, preTransferTimeMs: 0,
        startTransferTimeMs: 0, totalTimeMs: 10000, redirectTimeMs: 0
      };
      const timeout: RcpFailure = new RcpFailure(1007900028);
      expect(await attemptsFor(httpApiError(timeout, false, beforeConnect), true)).assertEqual(1);
      beforeConnect.connectTimeMs = 20;
      beforeConnect.preTransferTimeMs = 24;
      expect(await attemptsFor(httpApiError(timeout, false, beforeConnect), true)).assertEqual(2);
      expect(await attemptsFor(timeout, true)).assertEqual(2);
      expect(await attemptsFor(new SubsonicApiError(503, 'Service unavailable'), true)).assertEqual(2);
    });
  });
}
