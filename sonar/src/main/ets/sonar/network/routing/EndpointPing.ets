import { systemDateTime } from '@kit.BasicServicesKit';
import { SubsonicApiError } from '../../api/SubsonicTypes';
import { SavedAuth } from '../../auth/AuthStore';
import { AuthContext } from '../auth/AuthContext';
import { CancelToken } from '../transport/CancelToken';
import { HttpTransport } from '../transport/HttpTransport';

export function routingUptimeMs(): number {
  return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP);
}

export async function pingEndpoint(auth: SavedAuth, url: string, token: CancelToken): Promise<number> {
  const start: number = routingUptimeMs();
  await HttpTransport.probeRest(AuthContext.buildRestUrl('ping.view', [], auth, url), token);
  return routingUptimeMs() - start;
}

export async function findReachableEndpoint(auth: SavedAuth, attempt: CancelToken): Promise<string> {
  const token: CancelToken = new CancelToken();
  const cancel = (): void => token.cancel();
  attempt.onCancel(cancel);
  let serverError: SubsonicApiError | undefined;
  try {
    return await Promise.any(auth.serverUrls.map(async (url: string): Promise<string> => {
      try {
        await pingEndpoint(auth, url, token);
        return url;
      } catch (err) {
        if (err instanceof SubsonicApiError && err.code > 0 && err.code < 100) {
          serverError ??= err;
        }
        throw err as Error;
      }
    }));
  } catch (_err) {
    throw serverError ?? new SubsonicApiError(0, 'No server address responded');
  } finally {
    attempt.offCancel(cancel);
    token.cancel();
  }
}
