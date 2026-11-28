import { AuthStore, SavedAuth } from '../../auth/AuthStore';
import { SubsonicApiError } from '../../api/SubsonicTypes';
import { Md5Util } from '../../crypto/Md5Util';
import { SubsonicUrlUtil } from '../api/SubsonicUrlUtil';

const API_VERSION: string = '1.16.1';
const CLIENT_NAME: string = 'sonar';

export type MediaUrlKind = 'stream' | 'getCoverArt';

export class AuthContext {
  static tokenForPassword(password: string, salt: string): Promise<string> {
    return Md5Util.md5Hex(password + salt);
  }

  static getCredentials(): SavedAuth | null {
    return AuthStore.getInstance().getCredentials();
  }

  static buildRestUrl(api: string, extraParams: string[] = [],
    auth?: SavedAuth, targetEndpoint?: string): string {
    return AuthContext.buildMediaPathUrl(api, extraParams, auth, targetEndpoint);
  }

  static buildMediaUrl(kind: MediaUrlKind, extraParams: string[] = [],
    auth?: SavedAuth, targetEndpoint?: string): string {
    const endpointName: string = kind === 'stream' ? 'stream.view' : 'getCoverArt.view';
    return AuthContext.buildMediaPathUrl(endpointName, extraParams, auth, targetEndpoint);
  }

  private static buildMediaPathUrl(endpoint: string, extraParams: string[] = [],
    auth?: SavedAuth, targetEndpoint?: string): string {
    const a: SavedAuth | null = auth ?? AuthStore.getInstance().getCredentials();
    if (a === null) {
      throw new SubsonicApiError(-3, 'Not logged in');
    }
    const base: string = SubsonicUrlUtil.normalizeServerUrl(targetEndpoint ?? a.activeEndpoint);
    const isBinaryMedia: boolean = endpoint === 'stream.view' || endpoint === 'getCoverArt.view';
    const allParams: string[] = [
      'u=' + encodeURIComponent(a.username),
      'v=' + encodeURIComponent(API_VERSION),
      'c=' + encodeURIComponent(CLIENT_NAME),
      't=' + encodeURIComponent(a.token),
      's=' + encodeURIComponent(a.salt)
    ];
    if (!isBinaryMedia) {
      allParams.push('f=json');
    }
    if (a.authMode !== undefined && a.authMode !== 'subsonicToken') {
      throw new SubsonicApiError(-4, `Unsupported auth mode: ${a.authMode}`);
    }
    for (let i: number = 0; i < extraParams.length; i += 2) {
      const k: string = encodeURIComponent(extraParams[i]);
      const v: string = encodeURIComponent(extraParams[i + 1]);
      allParams.push(k + '=' + v);
    }
    return `${base}/rest/${endpoint}?${allParams.join('&')}`;
  }
}
