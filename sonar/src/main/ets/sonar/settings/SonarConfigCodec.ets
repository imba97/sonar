import { util } from '@kit.ArkTS';
import { RememberedLoginInfo } from '../auth/AuthStore';
import { ConfigCryptoUtil, ConfigEncryptedBlob } from '../crypto/ConfigCryptoUtil';
import { normalizeServerAddresses } from '../network/api/ServerAddresses';
import {
  SONAR_CONFIG_VERSION,
  SonarConfigEnvelope,
  SonarConfigPayload
} from './SonarConfigTypes';

export class ConfigCodecError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'ConfigCodecError';
  }
}

export class SonarConfigCodec {
  private static requirePassword(password: string): void {
    if (password.trim().length === 0) {
      throw new ConfigCodecError('请输入配置密码');
    }
  }

  static async exportConfig(info: RememberedLoginInfo, password: string): Promise<string> {
    SonarConfigCodec.requirePassword(password);
    const payload: SonarConfigPayload = {
      v: SONAR_CONFIG_VERSION,
      serverUrls: normalizeServerAddresses(info.serverUrls),
      username: info.username,
      password: info.password
    };
    SonarConfigCodec.validateAccount(payload);
    const plainJson = JSON.stringify(payload);
    const plainBytes = ConfigCryptoUtil.utf8ToBytes(plainJson);
    let encrypted: ConfigEncryptedBlob;
    try {
      encrypted = await ConfigCryptoUtil.encrypt(plainBytes, password);
    } catch (err) {
      throw new ConfigCodecError(`加密失败: ${(err as Error).message}`);
    }
    const base64Helper = new util.Base64Helper();
    const envelope: SonarConfigEnvelope = {
      v: SONAR_CONFIG_VERSION,
      salt: base64Helper.encodeToStringSync(encrypted.salt),
      iv: base64Helper.encodeToStringSync(encrypted.iv),
      tag: base64Helper.encodeToStringSync(encrypted.tag),
      data: base64Helper.encodeToStringSync(encrypted.cipher)
    };
    const envelopeJson = JSON.stringify(envelope);
    return base64Helper.encodeToStringSync(ConfigCryptoUtil.utf8ToBytes(envelopeJson));
  }

  static async importConfig(base64Input: string, password: string): Promise<SonarConfigPayload> {
    const base64: string = base64Input.replace(/\s+/g, '');
    if (base64.length === 0) {
      throw new ConfigCodecError('配置内容为空');
    }
    SonarConfigCodec.requirePassword(password);
    if (base64.length % 4 !== 0 || !/^[A-Za-z0-9+/]+={0,2}$/.test(base64)) {
      throw new ConfigCodecError('无效的 Base64 配置');
    }
    const base64Helper = new util.Base64Helper();
    let envelopeJson: string;
    try {
      const envelopeBytes = base64Helper.decodeSync(base64);
      envelopeJson = ConfigCryptoUtil.bytesToUtf8(envelopeBytes);
    } catch (_err) {
      throw new ConfigCodecError('无效的 Base64 配置');
    }
    let envelope: SonarConfigEnvelope;
    try {
      envelope = JSON.parse(envelopeJson) as SonarConfigEnvelope;
    } catch (_err) {
      throw new ConfigCodecError('配置格式损坏');
    }
    if (envelope === null || envelope.v !== SONAR_CONFIG_VERSION) {
      throw new ConfigCodecError('不支持的配置版本');
    }
    if (!envelope.salt || !envelope.iv || !envelope.tag || !envelope.data) {
      throw new ConfigCodecError('配置字段不完整');
    }
    let salt: Uint8Array;
    let iv: Uint8Array;
    let tag: Uint8Array;
    let cipher: Uint8Array;
    try {
      salt = base64Helper.decodeSync(envelope.salt);
      iv = base64Helper.decodeSync(envelope.iv);
      tag = base64Helper.decodeSync(envelope.tag);
      cipher = base64Helper.decodeSync(envelope.data);
    } catch (_err) {
      throw new ConfigCodecError('配置字段解码失败');
    }
    let plainBytes: Uint8Array;
    try {
      plainBytes = await ConfigCryptoUtil.decrypt(cipher, password, salt, iv, tag);
    } catch (_err) {
      throw new ConfigCodecError('密码错误或配置损坏');
    }
    let payload: SonarConfigPayload;
    try {
      payload = JSON.parse(ConfigCryptoUtil.bytesToUtf8(plainBytes)) as SonarConfigPayload;
    } catch (_err) {
      throw new ConfigCodecError('解密后配置格式损坏');
    }
    if (payload === null || payload.v !== envelope.v) {
      throw new ConfigCodecError('不支持的配置版本');
    }
    SonarConfigCodec.validateAccount(payload);
    if (!Array.isArray(payload.serverUrls)) {
      throw new ConfigCodecError('服务器地址格式错误');
    }
    return {
      v: payload.v, serverUrls: normalizeServerAddresses(payload.serverUrls),
      username: payload.username, password: payload.password
    };
  }

  private static validateAccount(payload: SonarConfigPayload): void {
    if (typeof payload.username !== 'string' || payload.username.trim().length === 0) {
      throw new ConfigCodecError('缺少用户名');
    }
    if (typeof payload.password !== 'string' || payload.password.length === 0) {
      throw new ConfigCodecError('缺少密码');
    }
  }
}
