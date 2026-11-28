import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { AuthStore, SavedAuth } from '../auth/AuthStore';
import { SubsonicUrlUtil } from '../network/api/SubsonicUrlUtil';

export class MediaCacheScope {
  readonly auth: SavedAuth;
  readonly key: string;
  readonly directory: string;
  readonly offlineDirectory: string;

  constructor(cacheDir: string, filesDir: string, auth: SavedAuth) {
    this.auth = auth;
    const server: string = SubsonicUrlUtil.normalizeServerUrl(auth.remoteServerUrl);
    this.key = MediaCacheScope.digest(JSON.stringify([server, auth.username]));
    this.directory = `${cacheDir}/sonar_media/${this.key}`;
    this.offlineDirectory = `${filesDir}/sonar_media/${this.key}/audio`;
  }

  isCurrent(): boolean {
    return AuthStore.getInstance().getCredentials() === this.auth;
  }

  static digest(value: string): string {
    try {
      const md = cryptoFramework.createMd('SHA256');
      md.updateSync({ data: new util.TextEncoder().encodeInto(value) });
      const bytes: Uint8Array = md.digestSync().data;
      let hex: string = '';
      for (let i: number = 0; i < bytes.length; i++) {
        hex += bytes[i].toString(16).padStart(2, '0');
      }
      return hex;
    } catch (err) {
      throw new Error(`Cannot compute media cache key: ${(err as Error).message}`);
    }
  }
}
