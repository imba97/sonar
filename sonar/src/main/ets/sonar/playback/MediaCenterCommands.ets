import { avSession } from '@kit.AVSessionKit';
import { Logger } from '../common/Logger';

export interface MediaCenterCommands {
  onPlay: () => Promise<void>;
  onPause: () => Promise<void>;
  onNext: () => Promise<void>;
  onPrevious: () => Promise<void>;
  onSeek: (positionMs: number) => Promise<void>;
}

function register(event: string, subscribe: () => void): void {
  try {
    subscribe();
  } catch (err) {
    Logger.warn('MediaCenter', `register ${event} failed: ${(err as Error).message}`);
  }
}

function dispatch(event: string, action: Promise<void> | undefined): void {
  if (action !== undefined) {
    void action.catch((err: Error) => Logger.warn('MediaCenter', `command ${event} failed: ${err.message}`));
  }
}

export function registerMediaCenterCommands(session: avSession.AVSession,
  current: () => MediaCenterCommands | null): void {
  register('play', () => session.on('play', () => dispatch('play', current()?.onPlay())));
  register('pause', () => session.on('pause', () => dispatch('pause', current()?.onPause())));
  register('stop', () => session.on('stop', () => dispatch('stop', current()?.onPause())));
  register('playNext', () => session.on('playNext', () => dispatch('playNext', current()?.onNext())));
  register('playPrevious', () => session.on('playPrevious', () => dispatch('playPrevious', current()?.onPrevious())));
  register('seek', () => session.on('seek', (positionMs: number) => dispatch('seek', current()?.onSeek(positionMs))));
}
