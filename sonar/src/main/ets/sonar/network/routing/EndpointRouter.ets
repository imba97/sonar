import { connection } from '@kit.NetworkKit';
import { SubsonicApiError } from '../../api/SubsonicTypes';
import { AuthStore, SavedAuth } from '../../auth/AuthStore';
import { Logger } from '../../common/Logger';
import { DefaultNetwork, NetworkStatus, NetworkType } from '../../common/NetworkStatus';
import { AuthContext } from '../auth/AuthContext';
import { CancelToken } from '../transport/CancelToken';
import { HttpTransport } from '../transport/HttpTransport';
import { EndpointHealth } from './EndpointHealth';
import { EndpointChangeEvent, EndpointChangeListener, ServerReachability, SwitchReason } from './EndpointTypes';

interface EndpointObservation {
  auth: SavedAuth;
  connection: connection.NetConnection;
  registered: boolean;
}

const PROBE_INTERVAL_MS: number = 60_000;
const RECOVERY_PROBE_INTERVAL_MS: number = 15_000;

export class EndpointRouter {
  private static readonly health: EndpointHealth = new EndpointHealth();
  private static readonly listeners: Set<EndpointChangeListener> = new Set();
  private static readonly networkListeners: Set<() => void> = new Set();
  private static observer: EndpointObservation | null = null;
  private static network: DefaultNetwork | null = null;
  private static probeToken: CancelToken | null = null;
  private static timer: number = -1;

  static getNetworkType(): NetworkType {
    return EndpointRouter.network?.type ?? NetworkStatus.getNetworkType();
  }

  static subscribeDefaultNetwork(listener: () => void): () => void {
    EndpointRouter.networkListeners.add(listener);
    return (): void => { EndpointRouter.networkListeners.delete(listener); };
  }

  static subscribe(listener: EndpointChangeListener): () => void {
    EndpointRouter.listeners.add(listener);
    return (): void => { EndpointRouter.listeners.delete(listener); };
  }

  static start(): void {
    const auth: SavedAuth | null = AuthStore.getInstance().getCredentials();
    if (auth === null || EndpointRouter.observer?.auth === auth) {
      return;
    }
    EndpointRouter.stop();
    try {
      const netConnection: connection.NetConnection = connection.createNetConnection();
      const observer: EndpointObservation = { auth, connection: netConnection, registered: false };
      EndpointRouter.observer = observer;
      const refresh = (lostNetworkId: number = -1): void => {
        if (EndpointRouter.observer === observer && EndpointRouter.isCurrent(auth)) {
          EndpointRouter.refreshNetwork(auth, lostNetworkId);
        }
      };
      netConnection.on('netAvailable', (): void => refresh());
      netConnection.on('netCapabilitiesChange', (): void => refresh());
      netConnection.on('netConnectionPropertiesChange', (info: connection.NetConnectionPropertyInfo): void => {
        if (EndpointRouter.observer === observer && EndpointRouter.isCurrent(auth) &&
          info.netHandle.netId === EndpointRouter.network?.id) {
          EndpointRouter.restartProbes(auth, true);
        }
      });
      netConnection.on('netLost', (lost: connection.NetHandle): void => refresh(lost.netId));
      netConnection.register((err) => {
        if (err) {
          Logger.warn('EndpointRouter', `register network listener failed: ${err.message}`);
        } else if (EndpointRouter.observer !== observer) {
          EndpointRouter.unregister(netConnection);
        } else {
          observer.registered = true;
        }
      });
    } catch (err) {
      Logger.warn('EndpointRouter', `start network listener failed: ${(err as Error).message}`);
    }
    EndpointRouter.refreshNetwork(auth);
  }

  static stop(): void {
    const observer: EndpointObservation | null = EndpointRouter.observer;
    EndpointRouter.observer = null;
    EndpointRouter.network = null;
    EndpointRouter.stopProbes();
    EndpointRouter.health.clear();
    if (observer?.registered) {
      EndpointRouter.unregister(observer.connection);
    }
  }

  static reconfigure(auth: SavedAuth, previousEndpoint: string): void {
    EndpointRouter.restartProbes(auth, false);
    if (previousEndpoint !== auth.activeEndpoint) {
      EndpointRouter.publishChange(previousEndpoint, auth.activeEndpoint, 'configuration');
    }
  }

  static async findReachable(auth: SavedAuth, attempt: CancelToken): Promise<string> {
    const token: CancelToken = new CancelToken();
    const cancel = (): void => token.cancel();
    attempt.onCancel(cancel);
    let serverError: SubsonicApiError | undefined;
    try {
      return await Promise.any(auth.serverUrls.map(async (url: string): Promise<string> => {
        try {
          await EndpointRouter.ping(auth, url, token);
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

  static rankedAddresses(auth: SavedAuth): string[] {
    return EndpointRouter.health.rank(auth.serverUrls, auth.activeEndpoint);
  }

  static recordSuccess(auth: SavedAuth, url: string): void {
    if (!EndpointRouter.isCurrent(auth) || !auth.serverUrls.includes(url)) {
      return;
    }
    EndpointRouter.health.recordSuccess(url);
    if (EndpointRouter.health.isFailed(auth.activeEndpoint)) {
      EndpointRouter.switchEndpoint(auth, url, 'request_failure');
    }
    EndpointRouter.publishReachability('reachable');
  }

  static recordFailure(auth: SavedAuth, url: string, reason: SwitchReason): void {
    if (!EndpointRouter.isCurrent(auth) || !auth.serverUrls.includes(url) ||
      EndpointRouter.getNetworkType() === 'none') {
      return;
    }
    EndpointRouter.health.recordFailure(url);
    if (auth.activeEndpoint === url) {
      const next: string = EndpointRouter.rankedAddresses(auth)[0];
      if (!EndpointRouter.health.isFailed(next)) {
        EndpointRouter.switchEndpoint(auth, next, reason);
      } else {
        EndpointRouter.publishReachability('unreachable');
        if (EndpointRouter.probeToken === null) {
          EndpointRouter.stopProbes();
          EndpointRouter.scheduleProbe(auth, RECOVERY_PROBE_INTERVAL_MS);
        }
      }
    }
  }

  private static refreshNetwork(auth: SavedAuth, lostNetworkId: number = -1): void {
    const detected: DefaultNetwork = NetworkStatus.getDefaultNetwork();
    const current: DefaultNetwork = detected.id === lostNetworkId ? { id: -1, type: 'none' } : detected;
    const previous: DefaultNetwork | null = EndpointRouter.network;
    if (previous?.id === current.id && previous.type === current.type) {
      return;
    }
    EndpointRouter.network = current;
    AppStorage.setOrCreate<string>('networkType', current.type);
    EndpointRouter.restartProbes(auth, true);
    for (const listener of EndpointRouter.networkListeners) {
      listener();
    }
  }

  private static restartProbes(auth: SavedAuth, selectFirst: boolean): void {
    EndpointRouter.stopProbes();
    EndpointRouter.health.clear();
    if (EndpointRouter.getNetworkType() !== 'none') {
      EndpointRouter.publishReachability('probing');
      void EndpointRouter.probe(auth, selectFirst);
    } else {
      EndpointRouter.publishReachability('unreachable');
    }
  }

  private static async probe(auth: SavedAuth, selectFirst: boolean = false): Promise<void> {
    EndpointRouter.timer = -1;
    const token: CancelToken = new CancelToken();
    EndpointRouter.probeToken = token;
    const addresses: string[] = auth.serverUrls.slice();
    let firstResponse: boolean = true;
    await Promise.all(addresses.map(async (url: string): Promise<void> => {
      const elapsed: number = await EndpointRouter.ping(auth, url, token).catch((): number => -1);
      if (EndpointRouter.probeToken !== token || !EndpointRouter.isCurrent(auth)) {
        return;
      }
      if (elapsed < 0) {
        EndpointRouter.health.recordFailure(url);
        return;
      }
      EndpointRouter.health.recordProbe(url, elapsed);
      if (selectFirst && firstResponse) {
        firstResponse = false;
        EndpointRouter.switchEndpoint(auth, url, 'probe');
        EndpointRouter.publishReachability('reachable');
      }
    }));
    if (EndpointRouter.probeToken !== token || !EndpointRouter.isCurrent(auth)) {
      return;
    }
    EndpointRouter.probeToken = null;
    const reachable: boolean = addresses.some((url: string): boolean => !EndpointRouter.health.isFailed(url));
    if (reachable) {
      EndpointRouter.switchEndpoint(auth, EndpointRouter.health.chooseMeasured(addresses, auth.activeEndpoint), 'probe');
    }
    EndpointRouter.publishReachability(reachable ? 'reachable' : 'unreachable');
    if (addresses.length > 1 || !reachable) {
      EndpointRouter.scheduleProbe(auth, reachable ? PROBE_INTERVAL_MS : RECOVERY_PROBE_INTERVAL_MS);
    }
  }

  private static scheduleProbe(auth: SavedAuth, delay: number): void {
    EndpointRouter.timer = setTimeout((): void => { void EndpointRouter.probe(auth); }, delay);
  }

  private static async ping(auth: SavedAuth, url: string, token: CancelToken): Promise<number> {
    const start: number = Date.now();
    await HttpTransport.probeRest(AuthContext.buildRestUrl('ping.view', [], auth, url), token);
    return Math.max(1, Date.now() - start);
  }

  private static stopProbes(): void {
    if (EndpointRouter.timer >= 0) {
      clearTimeout(EndpointRouter.timer);
      EndpointRouter.timer = -1;
    }
    EndpointRouter.probeToken?.cancel();
    EndpointRouter.probeToken = null;
  }

  private static unregister(netConnection: connection.NetConnection): void {
    try {
      netConnection.unregister((err) => {
        if (err) {
          Logger.warn('EndpointRouter', `stop network listener failed: ${err.message}`);
        }
      });
    } catch (err) {
      Logger.warn('EndpointRouter', `stop network listener failed: ${(err as Error).message}`);
    }
  }

  private static isCurrent(auth: SavedAuth): boolean {
    return auth === AuthStore.getInstance().getCredentials();
  }

  private static publishReachability(state: ServerReachability): void {
    AppStorage.setOrCreate<string>('serverReachability', state);
  }

  private static switchEndpoint(auth: SavedAuth, to: string, reason: SwitchReason): void {
    const from: string = auth.activeEndpoint;
    if (from !== to) {
      auth.activeEndpoint = to;
      EndpointRouter.publishChange(from, to, reason);
    }
  }

  private static publishChange(from: string, to: string, reason: SwitchReason): void {
    AppStorage.setOrCreate<string>('loggedInServer', to);
    const event: EndpointChangeEvent = { from, to, reason };
    for (const listener of Array.from(EndpointRouter.listeners)) {
      try {
        listener(event);
      } catch (err) {
        Logger.warn('EndpointRouter', `listener error: ${(err as Error).message}`);
      }
    }
  }
}
