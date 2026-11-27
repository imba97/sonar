import { connection } from '@kit.NetworkKit';
import { wifiManager } from '@kit.ConnectivityKit';
import { Logger } from './Logger';

export type NetworkType = 'wifi' | 'cellular' | 'none' | 'other';

export interface DefaultNetwork {
  id: number;
  type: NetworkType;
}

interface NetworkDetails {
  id: number;
  capabilities: connection.NetCapabilities;
}

/**
 * 网络状态检测工具。
 * 用于「非 WIFI 直接走远程、跳过本地探测」的门控，
 * 同时为后续缓存 / 听歌自动下载的流量提示预留接口。
 */
export class NetworkStatus {
  private static cachedWifiSsid: string = '';
  private static wifiNetworkId: number = -1;
  private static wifiRequest: number = 0;

  static refreshCachedWifiSsid(): void {
    const network: DefaultNetwork = NetworkStatus.getDefaultNetwork();
    const request: number = ++NetworkStatus.wifiRequest;
    if (network.type !== 'wifi' || network.id !== NetworkStatus.wifiNetworkId) {
      NetworkStatus.cachedWifiSsid = '';
      NetworkStatus.wifiNetworkId = network.type === 'wifi' ? network.id : -1;
    }
    if (network.type !== 'wifi') {
      return;
    }
    try {
      if (!wifiManager.isWifiActive()) {
        NetworkStatus.cachedWifiSsid = '';
        return;
      }
      wifiManager.getLinkedInfo().then((linkedInfo) => {
        if (request === NetworkStatus.wifiRequest && NetworkStatus.getDefaultNetwork().id === network.id) {
          NetworkStatus.cachedWifiSsid = NetworkStatus.normalizeSsid(linkedInfo.ssid);
        }
      }).catch((err: Error) => {
        Logger.warn('NetworkStatus', `refreshCachedWifiSsid failed: ${err.message}`);
      });
    } catch (err) {
      Logger.warn('NetworkStatus', `refreshCachedWifiSsid failed: ${(err as Error).message}`);
    }
  }
  private static readNetwork(): NetworkDetails | null {
    try {
      if (!connection.hasDefaultNetSync()) {
        return null;
      }
      const netHandle: connection.NetHandle = connection.getDefaultNetSync();
      return { id: netHandle.netId, capabilities: connection.getNetCapabilitiesSync(netHandle) };
    } catch (err) {
      Logger.warn('NetworkStatus', `readCapabilities failed: ${(err as Error).message}`);
      return null;
    }
  }

  static getDefaultNetwork(): DefaultNetwork {
    const network: NetworkDetails | null = NetworkStatus.readNetwork();
    if (network === null) {
      return { id: -1, type: 'none' };
    }
    const bearerTypes: connection.NetBearType[] = network.capabilities.bearerTypes ?? [];
    if (bearerTypes.includes(connection.NetBearType.BEARER_WIFI)) {
      return { id: network.id, type: 'wifi' };
    }
    if (bearerTypes.includes(connection.NetBearType.BEARER_CELLULAR)) {
      return { id: network.id, type: 'cellular' };
    }
    return { id: network.id, type: 'other' };
  }

  static getNetworkType(): NetworkType {
    return NetworkStatus.getDefaultNetwork().type;
  }

  static isOnWifi(): boolean {
    return NetworkStatus.getNetworkType() === 'wifi';
  }

  static getWifiSsid(): string {
    const network: DefaultNetwork = NetworkStatus.getDefaultNetwork();
    if (network.type !== 'wifi') {
      return '';
    }
    if (network.id === NetworkStatus.wifiNetworkId && NetworkStatus.cachedWifiSsid.length > 0) {
      return NetworkStatus.cachedWifiSsid;
    }
    NetworkStatus.refreshCachedWifiSsid();
    return '';
  }

  private static normalizeSsid(raw: string): string {
    if (raw.length >= 2 && raw.startsWith('"') && raw.endsWith('"')) {
      return raw.substring(1, raw.length - 1);
    }
    return raw;
  }

  /**
   * 是否为计费网络（蜂窝或被系统标记为计费的网络）。
   * 预留给缓存 / 自动下载的流量提示。
   */
  static isMetered(): boolean {
    const network: NetworkDetails | null = NetworkStatus.readNetwork();
    if (network === null) {
      return false;
    }
    const caps: connection.NetCapabilities = network.capabilities;
    const netCaps: connection.NetCap[] = caps.networkCap ?? [];
    if (netCaps.includes(connection.NetCap.NET_CAPABILITY_NOT_METERED)) {
      return false;
    }
    const bearerTypes: connection.NetBearType[] = caps.bearerTypes ?? [];
    return bearerTypes.includes(connection.NetBearType.BEARER_CELLULAR);
  }
}
