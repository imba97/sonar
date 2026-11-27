import { SubsonicApiError, SubsonicEnvelope } from '../../api/SubsonicTypes';
import { TaskPoolRunner } from '../../concurrency/TaskPoolRunner';

export class SubsonicResponseParser {
  static parseEnvelope<T extends SubsonicEnvelope>(text: string): T {
    return SubsonicResponseParser.unwrap<T>(JSON.parse(text) as Object);
  }

  static async parseEnvelopeAsync<T extends SubsonicEnvelope>(text: string): Promise<T> {
    let raw: Object;
    try {
      raw = await TaskPoolRunner.parseJsonText<Object>(text);
    } catch (_err) {
      throw new SubsonicApiError(0, 'Could not parse Subsonic response');
    }
    return SubsonicResponseParser.unwrap<T>(raw);
  }

  private static unwrap<T extends SubsonicEnvelope>(raw: Object): T {
    const env = raw !== null && typeof raw === 'object' ?
      (raw as Record<string, Object>)['subsonic-response'] as T | undefined : undefined;
    if (env === undefined || env === null || typeof env !== 'object' || Array.isArray(env)) {
      throw new SubsonicApiError(-1, 'Missing subsonic-response wrapper');
    }
    if (env.status === 'failed') {
      const code: number = typeof env.error?.code === 'number' ? env.error.code : -1;
      const message: string = typeof env.error?.message === 'string' ? env.error.message : 'Unknown error';
      throw new SubsonicApiError(code, message);
    }
    return env;
  }

  static isRetryableError(err: SubsonicApiError): boolean {
    if (err.code === 0) {
      return true;
    }
    if (err.code >= 500 && err.code < 600) {
      return true;
    }
    return false;
  }

  static isAuthError(err: SubsonicApiError): boolean {
    return err.code === 40 || err.code === 41;
  }

  static isNotFound(err: Error): boolean {
    return err instanceof SubsonicApiError && err.code === 70;
  }

  static shouldFallbackFromLocal(err: SubsonicApiError): boolean {
    if (SubsonicResponseParser.isAuthError(err)) {
      return false;
    }
    return SubsonicResponseParser.isRetryableError(err);
  }
}
