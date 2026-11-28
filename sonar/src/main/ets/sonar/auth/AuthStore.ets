import { common } from '@kit.AbilityKit';
import { preferences, relationalStore } from '@kit.ArkData';
import { Logger } from '../common/Logger';

const LEGACY_STORE_NAME: string = 'sonar_auth';
const CREDENTIALS_SCHEMA_VERSION: number = 3;
const AUTH_DATABASE: relationalStore.StoreConfig = {
  name: 'sonar_credentials.db',
  securityLevel: relationalStore.SecurityLevel.S4,
  encrypt: true
};
const CREATE_CREDENTIALS: string = `CREATE TABLE IF NOT EXISTS credentials (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  server_identity TEXT NOT NULL,
  server_urls TEXT NOT NULL,
  username TEXT NOT NULL,
  password TEXT NOT NULL,
  salt TEXT NOT NULL,
  token TEXT NOT NULL
)`;

export interface SavedAuth {
  serverIdentity: string;
  serverUrls: string[];
  activeEndpoint: string;
  username: string;
  salt: string;
  token: string;
  authMode?: 'subsonicToken';
}

export interface RememberedLoginInfo {
  serverUrls: string[];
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
      const db: relationalStore.RdbStore = await relationalStore.getRdbStore(context, AUTH_DATABASE);
      if (db.version < CREDENTIALS_SCHEMA_VERSION) {
        await preferences.deletePreferences(context, { name: LEGACY_STORE_NAME });
        await db.executeSql('DROP TABLE IF EXISTS credentials');
        await db.executeSql(CREATE_CREDENTIALS);
        db.version = CREDENTIALS_SCHEMA_VERSION;
      }
      const result: relationalStore.ResultSet = await db.querySql(
        "SELECT server_identity, server_urls, username, salt, token " +
        "FROM credentials WHERE id = 1 AND token <> ''");
      let auth: SavedAuth | null = null;
      try {
        if (result.goToFirstRow()) {
          const serverUrls: string[] = JSON.parse(result.getString(1)) as string[];
          auth = {
            serverIdentity: result.getString(0),
            serverUrls,
            activeEndpoint: serverUrls[0],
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
      const previous: relationalStore.ResultSet = await this.db.querySql(
        'SELECT server_identity, server_urls, username FROM credentials WHERE id = 1');
      try {
        if (previous.goToFirstRow() && previous.getString(2) === auth.username) {
          const previousUrls: string[] = JSON.parse(previous.getString(1)) as string[];
          if (previousUrls.some((url: string): boolean => auth.serverUrls.includes(url))) {
            auth.serverIdentity = previous.getString(0);
          }
        }
      } finally {
        previous.close();
      }
      await this.db.executeSql(
        'INSERT OR REPLACE INTO credentials (id, server_identity, server_urls, username, password, salt, token) ' +
        'VALUES (1, ?, ?, ?, ?, ?, ?)',
        [auth.serverIdentity, JSON.stringify(auth.serverUrls), auth.username, password, auth.salt, auth.token]);
    } catch (err) {
      throw new Error(`保存登录信息失败: ${(err as Error).message}`);
    }
    this.cachedAuth = auth;
  }

  async updateServerAddresses(current: SavedAuth, serverUrls: string[], endpoint: string): Promise<string> {
    if (this.db === null || this.cachedAuth !== current) {
      throw new Error('登录状态已变化，请重新打开服务器设置');
    }
    await this.db.executeSql('UPDATE credentials SET server_urls = ? WHERE id = 1', [JSON.stringify(serverUrls)]);
    const previous: string = current.activeEndpoint;
    current.serverUrls = serverUrls;
    current.activeEndpoint = endpoint;
    return previous;
  }

  async getRememberedLoginInfo(): Promise<RememberedLoginInfo> {
    try {
      await this.ensureReady();
      if (this.db !== null) {
        const result: relationalStore.ResultSet = await this.db.querySql(
          'SELECT server_urls, username, password FROM credentials WHERE id = 1');
        try {
          if (result.goToFirstRow()) {
            return {
              serverUrls: JSON.parse(result.getString(0)) as string[],
              username: result.getString(1),
              password: result.getString(2)
            };
          }
        } finally {
          result.close();
        }
      }
    } catch (err) {
      Logger.warn('AuthStore', `read remembered login failed: ${(err as Error).message}`);
    }
    return { serverUrls: [], username: '', password: '' };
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

  isLoggedIn(): boolean {
    return this.cachedAuth !== null;
  }
}
