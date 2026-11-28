import { SubsonicApiError } from '../../api/SubsonicTypes';
import { SubsonicUrlUtil } from './SubsonicUrlUtil';

export function normalizeServerAddresses(addresses: string[]): string[] {
  const urls: Set<string> = new Set();
  for (const address of addresses) {
    if (typeof address !== 'string') {
      throw new SubsonicApiError(-2, '服务器地址格式不正确');
    }
    if (address.trim().length > 0) {
      urls.add(SubsonicUrlUtil.normalizeServerUrl(address));
    }
  }
  if (urls.size === 0) {
    throw new SubsonicApiError(-2, '请输入服务器地址');
  }
  return Array.from(urls);
}

export function sameServerAddresses(left: string[], right: string[]): boolean {
  return left.length === right.length && left.every((url: string, index: number): boolean => url === right[index]);
}
