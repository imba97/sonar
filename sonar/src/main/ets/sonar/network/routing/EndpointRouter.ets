import { connection } from '@kit.NetworkKit';
import { common } from '@kit.AbilityKit';
import { AuthStore, EndpointType, SavedAuth } from '../../auth/AuthStore';
import { Logger } from '../../common/Logger';
import { DefaultNetwork, NetworkStatus, NetworkType } from '../../common/NetworkStatus';
import { AuthContext } from '../auth/AuthContext';
import { CancelToken } from '../transport/CancelToken';
import { HttpTransport } from '../transport/HttpTransport';
import { EndpointChangeEvent, EndpointChangeListener, SwitchReason } from './EndpointTypes';
import { WifiTrustCache } from './WifiTrustCache';

interface EndpointObservation {
  auth: SavedAuth;
  connection: connection.NetConnection;
  registered: boolean;
}

interface LocalProbe {
  auth: SavedAuth;
  networkId: number;
  token: CancelToken;
  timer: number;
  attempt: number;
  successReason: SwitchReason;
}

const UNKNOWN_PROBE_INTERVAL_MS: number = 10_000;
const UNKNOWN_PROBE_MAX_ATTEMPTS: number = 3;
const TRUSTED_PROBE_INTERVAL_MS: number = 3000;
const TRUSTED_PROBE_MAX_ATTEMPTS: number = 5;

export class EndpointRouter {
  private static readonly listeners: EndpointChangeListener[] = [];
  private static readonly networkListeners: Set<() => void> = new Set();
  private static observer: EndpointObservation | null = null;
  private static network: DefaultNetwork | null = null;
  private static probe: LocalProbe | null = null;

  static getActiveEndpoint(): EndpointType {
    return AuthStore.getInstance().getActiveEndpoint();
  }

  static isLocalBoostActive(): boolean {
    return EndpointRouter.getActiveEndpoint() === 'local';
  }

  static getNetworkType(): NetworkType {
    return EndpointRouter.network?.type ?? NetworkStatus.getNetworkType();
  }

  static subscribeDefaultNetwork(listener: () => void): () => void {
    EndpointRouter.networkListeners.add(listener);
    return (): void => { EndpointRouter.networkListeners.delete(listener); };
  }

  static subscribe(listener: EndpointChangeListener): () => void {
    EndpointRouter.listeners.push(listener);
    return (): void => {
      const idx: number = EndpointRouter.listeners.indexOf(listener);
      if (idx >= 0) {
        EndpointRouter.listeners.splice(idx, 1);
      }
    };
  }

  static async init(context: common.Context): Promise<void> {
    await WifiTrustCache.init(context);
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
    EndpointRouter.stopProbe();
    if (observer?.registered) {
      EndpointRouter.unregister(observer.connection);
    }
  }

  static async validateRemoteReachable(auth: SavedAuth, cancelToken?: CancelToken): Promise<void> {
    const url: string = AuthContext.buildRestUrl('ping.view', [], auth, 'remote');
    await HttpTransport.probeRest(url, cancelToken);
  }

  static handBackToRemote(reason: SwitchReason, failedLocalUrl?: string): void {
    const auth: SavedAuth | null = AuthStore.getInstance().getCredentials();
    if (auth !== null && (failedLocalUrl === undefined || auth.localServerUrl === failedLocalUrl)) {
      EndpointRouter.switchEndpoint(auth, 'remote', reason);
    }
  }

  private static unregister(netConnection: connection.NetConnection): void {
    try {
      netConnection.unregister((err) => {
        if (err) {
          Logger.warn('EndpointRouter', `unregister network listener failed: ${err.message}`);
        }
      });
    } catch (err) {
      Logger.warn('EndpointRouter', `stop network listener failed: ${(err as Error).message}`);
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
    EndpointRouter.stopProbe();
    AppStorage.setOrCreate<string>('networkType', current.type);
    for (const listener of EndpointRouter.networkListeners) {
      listener();
    }
    NetworkStatus.refreshCachedWifiSsid();
    EndpointRouter.switchEndpoint(auth, 'remote', current.type === 'cellular' ? 'cellular' : 'network_change');

    if (current.type === 'wifi' && (auth.localServerUrl ?? '').length > 0) {
      const probe: LocalProbe = {
        auth,
        networkId: current.id,
        token: new CancelToken(),
        timer: -1,
        attempt: 0,
        successReason: previous === null ? 'bootstrap_local' : 'probe_success'
      };
      EndpointRouter.probe = probe;
      void EndpointRouter.runProbe(probe);
    }
  }

  private static async runProbe(probe: LocalProbe): Promise<void> {
    probe.timer = -1;
    if (!EndpointRouter.isCurrentProbe(probe)) {
      return;
    }
    probe.attempt++;
    try {
      const url: string = AuthContext.buildRestUrl('ping.view', [], probe.auth, 'local');
      await HttpTransport.probeRest(url, probe.token);
    } catch (err) {
      if (EndpointRouter.isCurrentProbe(probe)) {
        Logger.warn('EndpointRouter', `local probe failed: ${(err as Error).message}`);
        EndpointRouter.retryProbe(probe);
      }
      return;
    }
    if (!EndpointRouter.isCurrentProbe(probe)) {
      return;
    }
    const ssid: string = NetworkStatus.getWifiSsid();
    EndpointRouter.probe = null;
    EndpointRouter.switchEndpoint(probe.auth, 'local', probe.successReason, ssid);
    if (ssid.length > 0) {
      void WifiTrustCache.recordLocalSuccess(ssid);
    }
  }

  private static retryProbe(probe: LocalProbe): void {
    const ssid: string = NetworkStatus.getWifiSsid();
    const trusted: boolean = WifiTrustCache.isTrusted(ssid);
    const maxAttempts: number = trusted ? TRUSTED_PROBE_MAX_ATTEMPTS : UNKNOWN_PROBE_MAX_ATTEMPTS;
    if (probe.attempt >= maxAttempts) {
      EndpointRouter.probe = null;
      if (trusted) {
        void WifiTrustCache.remove(ssid);
      }
      return;
    }
    const interval: number = trusted ? TRUSTED_PROBE_INTERVAL_MS : UNKNOWN_PROBE_INTERVAL_MS;
    probe.timer = setTimeout((): void => { void EndpointRouter.runProbe(probe); }, interval);
  }

  private static stopProbe(): void {
    const probe: LocalProbe | null = EndpointRouter.probe;
    EndpointRouter.probe = null;
    if (probe !== null) {
      if (probe.timer >= 0) {
        clearTimeout(probe.timer);
      }
      probe.token.cancel();
    }
  }

  private static isCurrentProbe(probe: LocalProbe): boolean {
    if (EndpointRouter.probe !== probe || !EndpointRouter.isCurrent(probe.auth)) {
      return false;
    }
    const network: DefaultNetwork = NetworkStatus.getDefaultNetwork();
    return network.type === 'wifi' && network.id === probe.networkId;
  }

  private static isCurrent(auth: SavedAuth): boolean {
    return auth === AuthStore.getInstance().getCredentials();
  }

  private static switchEndpoint(auth: SavedAuth, to: EndpointType, reason: SwitchReason, ssid?: string): void {
    const from: EndpointType = auth.activeEndpoint;
    if (from === to || !EndpointRouter.isCurrent(auth)) {
      return;
    }
    AuthStore.getInstance().setActiveEndpoint(to);
    const activeServer: string = AuthStore.resolveEndpointUrl(auth, to);
    AppStorage.setOrCreate<string>('loggedInServer', activeServer);
    AppStorage.setOrCreate<string>('loggedInEndpoint', to);
    const event: EndpointChangeEvent = { from, to, reason, ssid };
    for (const listener of EndpointRouter.listeners.slice()) {
      try {
        listener(event);
      } catch (err) {
        Logger.warn('EndpointRouter', `listener error: ${(err as Error).message}`);
      }
    }
  }
}
