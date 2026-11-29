import { BusinessError } from '@kit.BasicServicesKit';

const RETRY_BASE_DELAY_MS: number = 1500;
const MAX_RETRIES: number = 3;
const STABLE_PROGRESS_MS: number = 3000;
const MEDIA_IO_ERROR: number = 5400103;
const MEDIA_TIMEOUT: number = 5400104;
const NETWORK_HOST_NOT_FOUND: number = 5411001;
const NETWORK_UNAVAILABLE: number = 5411004;
const NETWORK_RESOURCE_NOT_FOUND: number = 5411007;
const NETWORK_SSL_ERROR: number = 5411009;
const PLAYBACK_TIMEOUT_NAME: string = 'PlaybackTimeoutError';

export function createPlaybackTimeoutError(message: string): Error {
  const error: Error = new Error(message);
  error.name = PLAYBACK_TIMEOUT_NAME;
  return error;
}

export function isRetryablePlaybackError(error: Error): boolean {
  const code: number = (error as BusinessError).code;
  return error.name === PLAYBACK_TIMEOUT_NAME || code === MEDIA_IO_ERROR || code === MEDIA_TIMEOUT ||
    (code >= NETWORK_HOST_NOT_FOUND && code <= NETWORK_UNAVAILABLE) || code === NETWORK_RESOURCE_NOT_FOUND ||
    code === NETWORK_SSL_ERROR;
}

export class PlaybackRecovery {
  active: boolean = false;
  positionMs: number = 0;
  private attempts: number = 0;
  private timer: number = -1;
  private generation: number = 0;

  begin(positionMs: number, keepAttempts: boolean): void {
    this.finish();
    if (!keepAttempts) {
      this.attempts = 0;
    }
    this.positionMs = positionMs;
    this.active = true;
  }

  schedule(retry: () => void): boolean {
    if (!this.active) {
      return false;
    }
    if (this.timer >= 0) {
      return true;
    }
    if (this.attempts >= MAX_RETRIES) {
      return false;
    }
    const generation: number = this.generation;
    const delay: number = ++this.attempts * RETRY_BASE_DELAY_MS;
    this.timer = setTimeout((): void => {
      if (generation === this.generation) {
        this.timer = -1;
        retry();
      }
    }, delay);
    return true;
  }

  clear(): void {
    this.finish();
    this.attempts = 0;
  }

  observeProgress(positionMs: number): void {
    if (this.attempts > 0 && positionMs - this.positionMs >= STABLE_PROGRESS_MS) {
      this.attempts = 0;
    }
  }

  finish(): void {
    this.generation++;
    this.active = false;
    if (this.timer >= 0) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }
}
