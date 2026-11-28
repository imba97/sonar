import { SavedAuth } from '../auth/AuthStore';
import { SubsonicUrlUtil } from '../network/api/SubsonicUrlUtil';

const CONFIG_KIND: string = 'sonar-server';
const CONFIG_VERSION: number = 1;
const MAX_QR_BYTES: number = 512;

interface ServerConfigQrPayload {
  kind: string;
  version: number;
  remoteServerUrl: string;
  localServerUrl?: string;
  username: string;
  salt: string;
  token: string;
}

export class ServerConfigQrCodec {
  static encode(auth: SavedAuth): string {
    const payload: ServerConfigQrPayload = {
      kind: CONFIG_KIND,
      version: CONFIG_VERSION,
      remoteServerUrl: auth.remoteServerUrl,
      localServerUrl: auth.localServerUrl,
      username: auth.username,
      salt: auth.salt,
      token: auth.token
    };
    const text: string = JSON.stringify(payload);
    // ArkUI 按 UTF-8 字节截断二维码内容。每个百分号转义对应一个字节。
    const byteLength: number = encodeURIComponent(text).replace(/%[0-9A-F]{2}/g, '.').length;
    if (byteLength > MAX_QR_BYTES) {
      throw new Error('服务器配置过长，无法生成二维码');
    }
    return text;
  }

  static decode(text: string): SavedAuth {
    let payload: ServerConfigQrPayload | null;
    try {
      payload = JSON.parse(text) as ServerConfigQrPayload | null;
    } catch (_err) {
      throw new Error('请扫描 Sonar 的服务器分享二维码');
    }
    if (payload === null || payload.kind !== CONFIG_KIND) {
      throw new Error('请扫描 Sonar 的服务器分享二维码');
    }
    if (payload.version !== CONFIG_VERSION) {
      throw new Error('不支持此服务器二维码版本');
    }
    if (typeof payload.remoteServerUrl !== 'string' ||
      (payload.localServerUrl !== undefined && typeof payload.localServerUrl !== 'string') ||
      typeof payload.username !== 'string' || payload.username.trim().length === 0 ||
      typeof payload.salt !== 'string' || !/^[a-z0-9]+$/i.test(payload.salt) ||
      typeof payload.token !== 'string' || !/^[a-f0-9]{32}$/i.test(payload.token)) {
      throw new Error('服务器二维码配置无效');
    }
    const localAddress: string = payload.localServerUrl?.trim() ?? '';
    return {
      remoteServerUrl: SubsonicUrlUtil.normalizeServerUrl(payload.remoteServerUrl),
      localServerUrl: localAddress.length > 0 ? SubsonicUrlUtil.normalizeServerUrl(localAddress) : undefined,
      activeEndpoint: 'remote',
      username: payload.username.trim(),
      salt: payload.salt,
      token: payload.token,
      authMode: 'subsonicToken'
    };
  }
}
