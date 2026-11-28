import { AuthSession } from '../auth/AuthSession';
import { AuthStore, SavedAuth } from '../auth/AuthStore';
import { CancelToken } from '../network/transport/CancelToken';

export class ViewRequest {
  readonly token: CancelToken = new CancelToken();
  readonly auth: SavedAuth | null = AuthStore.getInstance().getCredentials();

  requireActive(): void {
    if (this.token.isCancelled || this.auth !== AuthStore.getInstance().getCredentials()) {
      throw new Error('Request cancelled');
    }
  }
}

export interface ViewRequestError {
  message: string;
  expired: boolean;
}

export class ViewRequestGate {
  private active: ViewRequest | null = null;

  begin(): ViewRequest {
    this.cancel();
    const request: ViewRequest = new ViewRequest();
    this.active = request;
    return request;
  }

  cancel(): void {
    const previous: ViewRequest | null = this.active;
    this.active = null;
    previous?.token.cancel();
  }

  isCurrent(request: ViewRequest): boolean {
    return this.active === request && request.auth === AuthStore.getInstance().getCredentials();
  }

  finish(request: ViewRequest): boolean {
    if (this.active !== request) {
      return false;
    }
    this.active = null;
    request.token.cancel();
    return true;
  }

  async handleError(request: ViewRequest, error: Error, apply: (failure: ViewRequestError) => void): Promise<void> {
    if (!this.isCurrent(request)) {
      return;
    }
    const expired: boolean = await AuthSession.invalidateIfAuthError(error, () => this.isCurrent(request));
    if (this.active === request && (expired || this.isCurrent(request))) {
      apply({ message: expired ? '登录已失效，请重新登录' : error.message, expired: expired });
    }
  }
}
