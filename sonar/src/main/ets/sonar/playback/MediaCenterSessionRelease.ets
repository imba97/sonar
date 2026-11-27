import { avSession } from '@kit.AVSessionKit';
import { Logger } from '../common/Logger';

const DESTROY_CONFIRMATION_TIMEOUT_MS: number = 1500;

/** A destroy request may return before the platform can create another AVSession. */
export async function destroyMediaCenterSession(session: avSession.AVSession): Promise<void> {
  let confirm: () => void = (): void => {};
  const confirmation: Promise<void> = new Promise((resolve) => {
    confirm = (): void => resolve();
  });
  let controller: avSession.AVSessionController | null = null;
  let subscribed: boolean = false;
  let timer: number = -1;
  try {
    try {
      controller = await session.getController();
      controller.on('sessionDestroy', confirm);
      subscribed = true;
    } catch (err) {
      Logger.warn('MediaCenter', `observe session destruction failed: ${(err as Error).message}`);
    }
    await session.destroy();
    if (subscribed) {
      const timeout: Promise<void> = new Promise((resolve) => {
        timer = setTimeout((): void => {
          Logger.warn('MediaCenter', 'session destruction confirmation timed out');
          resolve();
        }, DESTROY_CONFIRMATION_TIMEOUT_MS);
      });
      await Promise.race([confirmation, timeout]);
    }
  } finally {
    if (timer >= 0) {
      clearTimeout(timer);
    }
    if (controller !== null) {
      try {
        // Destroying the session may already have closed its controller.
        await controller.destroy();
      } catch (_err) {
      }
    }
  }
}
