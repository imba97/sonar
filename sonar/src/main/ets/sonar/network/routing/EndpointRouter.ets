import { connection } from '@kit.NetworkKit';
import { AuthStore, SavedAuth } from '../../auth/AuthStore';
import { Logger } from '../../common/Logger';
import { DefaultNetwork, NetworkStatus, NetworkType } from '../../common/NetworkStatus';
import { CancelToken } from '../transport/CancelToken';
import { EndpointHealth } from './EndpointHealth';
import { findReachableEndpoint, pingEndpoint, routingUptimeMs } from './EndpointPing';
import { EndpointChangeEvent, EndpointChangeListener, ServerReachability, SwitchReason } from './EndpointTypes';
import { PlaybackEndpointProbe } from './PlaybackEndpointProbe';

interface EndpointObservation {
  auth: SavedAuth;
  connection: connection.NetConnection;
  registered: boolean;
}

export class EndpointRouter {
  private static readonly health: EndpointHealth = new EndpointHealth();
  private static readonly playbackProbe: PlaybackEndpointProbe = new PlaybackEndpointProbe();
  private static readonly listeners: Set<EndpointChangeListener> = new Set();
  private static readonly networkListeners: Set<() => void> = new Set();
  private static observer: EndpointObservation | null = null;
  private static network: DefaultNetwork | null = null;
  private static probeToken: CancelToken | null = null;
  private static routeVersion: number = 0;

  static getNetworkType(): NetworkType {
    return EndpointRouter.network?.type ?? NetworkStatus.getNetworkType();
  }

  static getRouteVersion(): number {
    return EndpointRouter.routeVersion;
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
    EndpointRouter.playbackProbe.reset();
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

  static findReachable(auth: SavedAuth, attempt: CancelToken): Promise<string> {
    return findReachableEndpoint(auth, attempt);
  }

  static rankedAddresses(auth: SavedAuth): string[] {
    return EndpointRouter.health.rank(auth.serverUrls, auth.activeEndpoint);
  }

  static measureForNextTrack(auth: SavedAuth, remainingMs: number): void {
    if (!EndpointRouter.isCurrent(auth) || EndpointRouter.probeToken !== null ||
      EndpointRouter.getNetworkType() === 'none') {
      return;
    }
    EndpointRouter.playbackProbe.measure(auth.serverUrls, remainingMs, routingUptimeMs(),
      (url: string, token: CancelToken): Promise<number> => pingEndpoint(auth, url, token));
  }

  static beginPlaybackTrack(auth: SavedAuth): void {
    if (EndpointRouter.isCurrent(auth)) {
      const next: string | undefined = EndpointRouter.playbackProbe.beginTrack(auth.activeEndpoint);
      if (next !== undefined && auth.serverUrls.includes(next)) {
        EndpointRouter.health.recordSuccess(next);
        EndpointRouter.switchEndpoint(auth, next, 'track_boundary');
        EndpointRouter.publishReachability('reachable');
      }
    }
  }

  static recordSuccess(auth: SavedAuth, url: string, routeVersion: number): void {
    if (!EndpointRouter.canRecord(auth, url, routeVersion)) {
      return;
    }
    EndpointRouter.health.recordSuccess(url);
    if (EndpointRouter.health.isFailed(auth.activeEndpoint)) {
      EndpointRouter.switchEndpoint(auth, url, 'request_failure');
    }
    EndpointRouter.publishReachability('reachable');
  }

  static recordFailure(auth: SavedAuth, url: string, routeVersion: number, reason: SwitchReason): void {
    if (!EndpointRouter.canRecord(auth, url, routeVersion)) {
      return;
    }
    EndpointRouter.playbackProbe.exclude(url);
    EndpointRouter.health.recordFailure(url);
    if (auth.activeEndpoint === url) {
      const next: string = EndpointRouter.rankedAddresses(auth)[0];
      if (!EndpointRouter.health.isFailed(next)) {
        EndpointRouter.switchEndpoint(auth, next, reason);
      } else {
        EndpointRouter.publishReachability('unreachable');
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
      EndpointRouter.playbackProbe.onImmediateProbe(routingUptimeMs());
      EndpointRouter.publishReachability('probing');
      void EndpointRouter.probe(auth, selectFirst);
    } else {
      EndpointRouter.playbackProbe.cancel();
      EndpointRouter.publishReachability('unreachable');
    }
  }

  private static async probe(auth: SavedAuth, selectFirst: boolean): Promise<void> {
    const token: CancelToken = new CancelToken();
    EndpointRouter.probeToken = token;
    const addresses: string[] = auth.serverUrls.slice();
    let firstResponse: boolean = true;
    await Promise.all(addresses.map(async (url: string): Promise<void> => {
      const elapsed: number = await pingEndpoint(auth, url, token).catch((): number => -1);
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
  }

  private static stopProbes(): void {
    EndpointRouter.routeVersion++;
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

  private static canRecord(auth: SavedAuth, url: string, routeVersion: number): boolean {
    return routeVersion === EndpointRouter.routeVersion && EndpointRouter.isCurrent(auth) &&
      auth.serverUrls.includes(url) && EndpointRouter.getNetworkType() !== 'none';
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
