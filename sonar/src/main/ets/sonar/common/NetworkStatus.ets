import { connection } from '@kit.NetworkKit';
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

export class NetworkStatus {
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
