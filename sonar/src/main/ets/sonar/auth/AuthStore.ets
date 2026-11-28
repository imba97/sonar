import { common } from '@kit.AbilityKit';
import { preferences, relationalStore } from '@kit.ArkData';
import { Logger } from '../common/Logger';

const LEGACY_STORE_NAME: string = 'sonar_auth';
const PASSWORD_OPT_IN_VERSION: number = 1;
const AUTH_DATABASE: relationalStore.StoreConfig = {
  name: 'sonar_credentials.db',
  securityLevel: relationalStore.SecurityLevel.S4,
  encrypt: true
};
const CREATE_CREDENTIALS: string = `CREATE TABLE IF NOT EXISTS credentials (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  remote_url TEXT NOT NULL,
  local_url TEXT NOT NULL,
  active_endpoint TEXT NOT NULL,
  username TEXT NOT NULL,
  password TEXT NOT NULL,
  salt TEXT NOT NULL,
  token TEXT NOT NULL
)`;

export type EndpointType = 'remote' | 'local';

export interface SavedAuth {
  remoteServerUrl: string;
  localServerUrl?: string;
  activeEndpoint: EndpointType;
  username: string;
  salt: string;
  token: string;
  authMode?: 'subsonicToken';
}

export interface RememberedLoginInfo {
  remoteServerUrl: string;
  localServerUrl: string;
  username: string;
  password: string;
}

export class AuthStore {
  private static readonly instance: AuthStore = new AuthStore();

  private db: relationalStore.RdbStore | null = null;
  private context: common.UIAbilityContext | null = null;
  private initTask: Promise<void> | null = null;
  private cachedAuth: SavedAuth | null = null;

  private constructor() {
  }

  static getInstance(): AuthStore {
    return AuthStore.instance;
  }

  static resolveEndpointUrl(auth: SavedAuth, endpoint: EndpointType): string {
    if (endpoint === 'local' && auth.localServerUrl) {
      return auth.localServerUrl;
    }
    return auth.remoteServerUrl;
  }

  async init(context: common.UIAbilityContext): Promise<void> {
    this.context = context;
    await this.ensureReady();
  }

  async ensureReady(): Promise<void> {
    if (this.db !== null || this.context === null) {
      return;
    }
    if (this.initTask !== null) {
      await this.initTask;
      return;
    }
    this.initTask = this.open(this.context);
    try {
      await this.initTask;
    } finally {
      this.initTask = null;
    }
  }

  private async open(context: common.UIAbilityContext): Promise<void> {
    try {
      // Purge the previous plaintext store before loading the new credentials.
      await preferences.deletePreferences(context, { name: LEGACY_STORE_NAME });
      const db: relationalStore.RdbStore = await relationalStore.getRdbStore(context, AUTH_DATABASE);
      await db.executeSql(CREATE_CREDENTIALS);
      if (db.version < PASSWORD_OPT_IN_VERSION) {
        await db.executeSql("UPDATE credentials SET password = '' WHERE id = 1");
        db.version = PASSWORD_OPT_IN_VERSION;
      }
      const result: relationalStore.ResultSet = await db.querySql(
        "SELECT remote_url, local_url, username, salt, token " +
        "FROM credentials WHERE id = 1 AND token <> ''");
      let auth: SavedAuth | null = null;
      try {
        if (result.goToFirstRow()) {
          const localUrl: string = result.getString(1);
          auth = {
            remoteServerUrl: result.getString(0),
            localServerUrl: localUrl.length > 0 ? localUrl : undefined,
            activeEndpoint: 'remote',
            username: result.getString(2),
            salt: result.getString(3),
            token: result.getString(4),
            authMode: 'subsonicToken'
          };
        }
      } finally {
        result.close();
      }
      this.db = db;
      this.cachedAuth = auth;
    } catch (err) {
      throw new Error(`登录存储初始化失败: ${(err as Error).message}`);
    }
  }

  async save(auth: SavedAuth, password: string): Promise<void> {
    await this.ensureReady();
    if (this.db === null) {
      throw new Error('登录存储未就绪');
    }
    try {
      await this.db.executeSql(
        'INSERT OR REPLACE INTO credentials (id, remote_url, local_url, active_endpoint, username, password, salt, token) ' +
        'VALUES (1, ?, ?, ?, ?, ?, ?, ?)',
        [auth.remoteServerUrl, auth.localServerUrl ?? '', 'remote',
          auth.username, password, auth.salt, auth.token]);
    } catch (err) {
      throw new Error(`保存登录信息失败: ${(err as Error).message}`);
    }
    this.cachedAuth = auth;
  }

  async updateServerAddresses(current: SavedAuth, updated: SavedAuth): Promise<SavedAuth> {
    if (this.db === null || this.cachedAuth !== current) {
      throw new Error('登录状态已变化，请重新打开服务器设置');
    }
    await this.db.executeSql(
      'UPDATE credentials SET remote_url = ?, local_url = ? WHERE id = 1',
      [updated.remoteServerUrl, updated.localServerUrl ?? '']);
    if (current.remoteServerUrl === updated.remoteServerUrl) {
      current.localServerUrl = updated.localServerUrl;
      return current;
    }
    this.cachedAuth = updated;
    return updated;
  }

  async getRememberedLoginInfo(): Promise<RememberedLoginInfo> {
    try {
      await this.ensureReady();
      if (this.db !== null) {
        const result: relationalStore.ResultSet = await this.db.querySql(
          'SELECT remote_url, local_url, username, password FROM credentials WHERE id = 1');
        try {
          if (result.goToFirstRow()) {
            return {
              remoteServerUrl: result.getString(0),
              localServerUrl: result.getString(1),
              username: result.getString(2),
              password: result.getString(3)
            };
          }
        } finally {
          result.close();
        }
      }
    } catch (err) {
      Logger.warn('AuthStore', `read remembered login failed: ${(err as Error).message}`);
    }
    return { remoteServerUrl: '', localServerUrl: '', username: '', password: '' };
  }

  async clear(): Promise<void> {
    if (this.db !== null) {
      try {
        await this.db.executeSql("UPDATE credentials SET password = '', salt = '', token = '' WHERE id = 1");
      } catch (err) {
        throw new Error(`清除登录会话失败: ${(err as Error).message}`);
      }
    }
    this.cachedAuth = null;
  }

  getCredentials(): SavedAuth | null {
    return this.cachedAuth;
  }

  getActiveEndpoint(): EndpointType {
    return this.cachedAuth?.activeEndpoint ?? 'remote';
  }

  hasLocalServerUrl(): boolean {
    return (this.cachedAuth?.localServerUrl ?? '').length > 0;
  }

  setActiveEndpoint(endpoint: EndpointType): void {
    const auth: SavedAuth | null = this.cachedAuth;
    if (auth === null || this.db === null) {
      return;
    }
    auth.activeEndpoint = endpoint === 'local' && this.hasLocalServerUrl() ? 'local' : 'remote';
  }

  isLoggedIn(): boolean {
    return this.cachedAuth !== null;
  }
}
