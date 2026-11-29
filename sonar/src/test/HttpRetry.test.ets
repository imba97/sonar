import { describe, expect, it } from '@ohos/hypium';
import { rcp } from '@kit.RemoteCommunicationKit';
import { SubsonicApiError } from '../main/ets/sonar/api/SubsonicTypes';
import { getHttpProfileConfig, HttpProfile } from '../main/ets/sonar/network/transport/HttpProfiles';
import {
  canRetryViaAnotherEndpoint, httpApiError, isHttpConnectionFailure, retryHttpRequest
} from '../main/ets/sonar/network/transport/HttpRequestRetry';

class RcpFailure extends Error {
  readonly code: number;

  constructor(code: number) {
    super('RCP failure');
    this.code = code;
  }
}

async function attemptsFor(error: Object, profile: HttpProfile, tryOnce: boolean = false): Promise<number> {
  let attempts: number = 0;
  try {
    await retryHttpRequest<void>(profile, undefined, (): Promise<void> => {
      attempts++;
      return Promise.reject(error);
    }, tryOnce);
  } catch (_err) {
  }
  return attempts;
}

export default function httpRetryTest(): void {
  describe('HttpRetry', () => {
    it('limits each address to one attempt without lowering the read timeout', 0, async () => {
      expect(getHttpProfileConfig('json').readTimeoutMs).assertEqual(15000);
      expect(getHttpProfileConfig('binarySmall').readTimeoutMs).assertEqual(12000);
      expect(await attemptsFor(new RcpFailure(1007900007), 'json', true)).assertEqual(1);
      expect(await attemptsFor(new RcpFailure(1007900028), 'binarySmall', true)).assertEqual(1);
      expect(await attemptsFor(new SubsonicApiError(503, 'Service unavailable'), 'json', true)).assertEqual(1);
      expect(await attemptsFor(new RcpFailure(1007900007), 'json')).assertEqual(2);
      expect(await attemptsFor(new RcpFailure(1007900028), 'json')).assertEqual(2);
      expect(await attemptsFor(new RcpFailure(1007900028), 'submit')).assertEqual(1);
    });

    it('fails over writes only for confirmed DNS or connect failures', 0, () => {
      expect(canRetryViaAnotherEndpoint(httpApiError(new RcpFailure(1007900007)), true)).assertTrue();
      expect(canRetryViaAnotherEndpoint(httpApiError(new RcpFailure(1007900028)), true)).assertFalse();
      const unavailable: SubsonicApiError = new SubsonicApiError(503, 'Service unavailable');
      expect(canRetryViaAnotherEndpoint(unavailable, false)).assertTrue();
      expect(canRetryViaAnotherEndpoint(unavailable, true)).assertFalse();
    });

    it('distinguishes a connection timeout from a slow response', 0, async () => {
      const beforeConnect: rcp.TimeInfo = {
        nameLookupTimeMs: 10, connectTimeMs: 0, tlsHandshakeTimeMs: 0, preTransferTimeMs: 0,
        startTransferTimeMs: 0, totalTimeMs: 10000, redirectTimeMs: 0
      };
      const timeout: RcpFailure = new RcpFailure(1007900028);
      expect(isHttpConnectionFailure(httpApiError(timeout, false, beforeConnect))).assertTrue();
      expect(canRetryViaAnotherEndpoint(httpApiError(timeout, false, beforeConnect), true)).assertFalse();
      beforeConnect.connectTimeMs = 20;
      beforeConnect.preTransferTimeMs = 24;
      expect(isHttpConnectionFailure(httpApiError(timeout, false, beforeConnect))).assertFalse();
      expect(isHttpConnectionFailure(httpApiError(timeout))).assertFalse();
    });
  });
}
