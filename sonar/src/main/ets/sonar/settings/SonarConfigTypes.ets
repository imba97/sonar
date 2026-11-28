import { RememberedLoginInfo } from '../auth/AuthStore';

export const SONAR_CONFIG_VERSION: number = 3;

export interface SonarConfigPayload extends RememberedLoginInfo {
  v: number;
}

export interface SonarConfigEnvelope {
  v: number;
  salt: string;
  iv: string;
  tag: string;
  data: string;
}
