import { common, wantAgent } from '@kit.AbilityKit';
import type { WantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { notificationManager } from '@kit.NotificationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Logger } from '../common/Logger';
import { PlaybackDisplayState, PlaybackSnapshot } from './PlaybackSnapshot';
import { PlaybackStore } from './PlaybackStore';

const NOTIFICATION_ID: number = 1001;
const SLOT_TYPE: notificationManager.SlotType = notificationManager.SlotType.SOCIAL_COMMUNICATION;
const ABILITY_NAME: string = 'SonarAbility';

/** 已存在后台任务时再次启动返回的错误码（按官方错误码常量识别，兼容多语言 message）。 */
const ERR_BACKGROUND_ALREADY_STARTED: number = 9800005;
const ERR_NOTIFICATION_NOT_FOUND: number = 1600007;

export class BackgroundPlayback {
  private static context: common.UIAbilityContext | null = null;
  private static started: boolean = false;
  private static slotInitialized: boolean = false;
  private static agent: WantAgent | null = null;
  private static unsubscribe: (() => void) | null = null;
  private static observed: PlaybackDisplayState | null = null;
  private static pending: PlaybackDisplayState | null = null;
  private static updateTask: Promise<void> | null = null;
  private static notificationVisible: boolean = false;

  static setContext(context: common.UIAbilityContext): void {
    BackgroundPlayback.context = context;
    if (BackgroundPlayback.unsubscribe === null) {
      BackgroundPlayback.unsubscribe = PlaybackStore.subscribe((snapshot: PlaybackSnapshot): void => {
        BackgroundPlayback.enqueue(snapshot.display);
      });
    }
  }

  private static enqueue(display: PlaybackDisplayState): void {
    const previous: PlaybackDisplayState | null = BackgroundPlayback.observed;
    if (previous === display || (previous !== null && previous.phase === display.phase &&
      previous.isBuffering === display.isBuffering && previous.track?.id === display.track?.id &&
      previous.track?.title === display.track?.title && previous.track?.artist === display.track?.artist)) {
      return;
    }
    BackgroundPlayback.observed = display;
    BackgroundPlayback.pending = display;
    if (BackgroundPlayback.updateTask === null) {
      BackgroundPlayback.updateTask = Promise.resolve().then(() => BackgroundPlayback.updateNotification());
    }
  }

  private static async updateNotification(): Promise<void> {
    try {
      while (BackgroundPlayback.pending !== null) {
        const display: PlaybackDisplayState = BackgroundPlayback.pending;
        BackgroundPlayback.pending = null;
        try {
          await BackgroundPlayback.syncNotification(display);
        } catch (err) {
          Logger.warn('BackgroundPlayback', `notification update failed: ${(err as Error).message}`);
        }
      }
    } finally {
      BackgroundPlayback.updateTask = null;
    }
  }

  private static async syncNotification(display: PlaybackDisplayState): Promise<void> {
    const track = display.track;
    if (track === null || display.phase === 'idle') {
      await BackgroundPlayback.stop();
      return;
    }
    const playing: boolean = display.isPlaying() && !display.isBuffering;
    if (playing) {
      await BackgroundPlayback.ensureNotificationSlot();
      if (BackgroundPlayback.unsubscribe !== null && BackgroundPlayback.pending === null) {
        await BackgroundPlayback.ensureBackgroundTask();
      }
    }
    if (BackgroundPlayback.unsubscribe !== null && BackgroundPlayback.pending === null &&
      (playing || BackgroundPlayback.started || BackgroundPlayback.notificationVisible)) {
      await BackgroundPlayback.publishNotification(track.title, track.artist, display);
    }
  }

  private static async stop(): Promise<void> {
    if (BackgroundPlayback.context === null) {
      return;
    }
    if (BackgroundPlayback.started) {
      try {
        await backgroundTaskManager.stopBackgroundRunning(BackgroundPlayback.context);
      } catch (err) {
        Logger.warn('BackgroundPlayback', `stopBackgroundRunning failed: ${(err as Error).message}`);
      }
      BackgroundPlayback.started = false;
    }
    if (BackgroundPlayback.notificationVisible) {
      try {
        await notificationManager.cancel(NOTIFICATION_ID);
        BackgroundPlayback.notificationVisible = false;
      } catch (err) {
        if ((err as BusinessError).code === ERR_NOTIFICATION_NOT_FOUND) {
          BackgroundPlayback.notificationVisible = false;
        } else {
          Logger.warn('BackgroundPlayback', `cancel notification failed: ${(err as Error).message}`);
        }
      }
    }
  }

  static async release(): Promise<void> {
    BackgroundPlayback.unsubscribe?.();
    BackgroundPlayback.unsubscribe = null;
    BackgroundPlayback.observed = null;
    BackgroundPlayback.pending = null;
    await BackgroundPlayback.updateTask;
    await BackgroundPlayback.stop();
    BackgroundPlayback.agent = null;
    BackgroundPlayback.context = null;
  }

  private static async ensureBackgroundTask(): Promise<void> {
    if (BackgroundPlayback.context === null || BackgroundPlayback.started) {
      return;
    }
    try {
      const agent = await BackgroundPlayback.ensureWantAgent();
      if (agent === null) {
        Logger.warn('BackgroundPlayback', 'startBackgroundRunning skipped: wantAgent unavailable');
        return;
      }
      await backgroundTaskManager.startBackgroundRunning(
        BackgroundPlayback.context,
        backgroundTaskManager.BackgroundMode.AUDIO_PLAYBACK,
        agent
      );
      BackgroundPlayback.started = true;
    } catch (err) {
      const code: number = (err as BusinessError).code ?? 0;
      const message: string = (err as Error).message;
      if (code === ERR_BACKGROUND_ALREADY_STARTED) {
        // 后台任务已在运行（常见于后台恢复场景），按"已启动"处理，避免被误判为失败。
        BackgroundPlayback.started = true;
        return;
      }
      Logger.error('BackgroundPlayback', `startBackgroundRunning failed code=${code}: ${message}`);
    }
  }

  private static async ensureNotificationSlot(): Promise<void> {
    if (BackgroundPlayback.slotInitialized) {
      return;
    }
    try {
      await notificationManager.addSlot(SLOT_TYPE);
      BackgroundPlayback.slotInitialized = true;
    } catch (err) {
      Logger.warn('BackgroundPlayback', `addSlot failed: ${(err as Error).message}`);
    }
  }

  private static async ensureWantAgent(): Promise<WantAgent | null> {
    if (BackgroundPlayback.agent !== null) {
      return BackgroundPlayback.agent;
    }
    if (BackgroundPlayback.context === null) {
      return null;
    }
    const bundleName: string = BackgroundPlayback.context.abilityInfo.bundleName;
    const info: wantAgent.WantAgentInfo = {
      wants: [{
        bundleName,
        abilityName: ABILITY_NAME
      }],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 0,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    try {
      BackgroundPlayback.agent = await wantAgent.getWantAgent(info);
    } catch (err) {
      Logger.warn('BackgroundPlayback', `getWantAgent failed: ${(err as Error).message}`);
      return null;
    }
    return BackgroundPlayback.agent;
  }

  private static notificationStatus(display: PlaybackDisplayState): string {
    if (display.isBuffering) {
      return BackgroundPlayback.resolveString('notification_status_buffering', '正在缓冲');
    }
    switch (display.phase) {
      case 'loading': return BackgroundPlayback.resolveString('notification_status_loading', '正在加载');
      case 'playing': return BackgroundPlayback.resolveString('notification_status_playing', '正在播放');
      case 'error': return BackgroundPlayback.resolveString('notification_status_failed', '播放失败');
      default: return BackgroundPlayback.resolveString('notification_status_paused', '已暂停播放');
    }
  }

  private static async publishNotification(songTitle: string, songArtist: string,
    display: PlaybackDisplayState): Promise<void> {
    const title: string = songTitle.length > 0
      ? songTitle
      : BackgroundPlayback.resolveString('notification_unknown_title', 'Sonar');
    const text: string = songArtist.length > 0
      ? songArtist
      : BackgroundPlayback.resolveString('notification_unknown_artist', '未知歌手');
    const request: notificationManager.NotificationRequest = {
      id: NOTIFICATION_ID,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: {
          title,
          text,
          additionalText: BackgroundPlayback.notificationStatus(display)
        }
      },
      deliveryTime: Date.now(),
      showDeliveryTime: true,
      tapDismissed: false
    };
    try {
      await notificationManager.publish(request);
      BackgroundPlayback.notificationVisible = true;
    } catch (err) {
      Logger.warn('BackgroundPlayback', `publish notification failed: ${(err as Error).message}`);
    }
  }

  private static resolveString(name: string, fallback: string): string {
    if (BackgroundPlayback.context === null) {
      return fallback;
    }
    try {
      return BackgroundPlayback.context.resourceManager.getStringByNameSync(name);
    } catch (_err) {
      return fallback;
    }
  }
}
