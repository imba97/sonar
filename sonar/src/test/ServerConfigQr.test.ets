import { describe, expect, it } from '@ohos/hypium';
import { SavedAuth } from '../main/ets/sonar/auth/AuthStore';
import { ServerConfigQrCodec } from '../main/ets/sonar/settings/ServerConfigQrCodec';

function exampleAuth(): SavedAuth {
  return {
    remoteServerUrl: 'https://music.example.com/navidrome',
    localServerUrl: 'http://192.168.1.10:4533',
    activeEndpoint: 'local',
    username: '音乐用户',
    salt: 'abc123',
    token: '0123456789abcdef0123456789abcdef'
  };
}

function decodeError(text: string): string {
  try {
    ServerConfigQrCodec.decode(text);
    return '';
  } catch (err) {
    return (err as Error).message;
  }
}

export default function serverConfigQrTest(): void {
  describe('ServerConfigQr', () => {
    it('round trips both addresses and token credentials from a LAN session', 0, () => {
      const auth: SavedAuth = exampleAuth();
      const imported: SavedAuth = ServerConfigQrCodec.decode(ServerConfigQrCodec.encode(auth));
      expect(imported.remoteServerUrl).assertEqual(auth.remoteServerUrl);
      expect(imported.localServerUrl).assertEqual(auth.localServerUrl);
      expect(imported.username).assertEqual(auth.username);
      expect(imported.salt).assertEqual(auth.salt);
      expect(imported.token).assertEqual(auth.token);
      expect(imported.activeEndpoint).assertEqual('remote');
    });

    it('round trips a configuration without a LAN address', 0, () => {
      const auth: SavedAuth = exampleAuth();
      auth.localServerUrl = undefined;
      const imported: SavedAuth = ServerConfigQrCodec.decode(ServerConfigQrCodec.encode(auth));
      expect(imported.localServerUrl === undefined).assertTrue();
    });

    it('rejects unrelated, unsupported and malformed QR data', 0, () => {
      const auth: SavedAuth = exampleAuth();
      const text: string = ServerConfigQrCodec.encode(auth);
      expect(decodeError('https://example.com')).assertEqual('请扫描 Sonar 的服务器分享二维码');
      expect(decodeError(text.replace('"version":1', '"version":2'))).assertEqual('不支持此服务器二维码版本');
      expect(decodeError(text.replace(auth.token, 'invalid'))).assertEqual('服务器二维码配置无效');
      expect(decodeError(text.replace(auth.remoteServerUrl, 'file:///tmp'))).assertContain('服务器地址格式不正确');
    });

    it('rejects a payload that would be truncated by the QR component', 0, () => {
      const auth: SavedAuth = exampleAuth();
      auth.username = '乐'.repeat(200);
      let message: string = '';
      try {
        ServerConfigQrCodec.encode(auth);
      } catch (err) {
        message = (err as Error).message;
      }
      expect(message).assertEqual('服务器配置过长，无法生成二维码');
    });
  });
}
