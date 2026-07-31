import { common, wantAgent } from '@kit.AbilityKit';
import type { WantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { notificationManager } from '@kit.NotificationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Logger } from '../common/Logger';

const NOTIFICATION_ID: number = 1001;
const SLOT_TYPE: notificationManager.SlotType = notificationManager.SlotType.SOCIAL_COMMUNICATION;
const ABILITY_NAME: string = 'SonarAbility';

/** 已存在后台任务时再次启动返回的错误码（按官方错误码常量识别，兼容多语言 message）。 */
const ERR_BACKGROUND_ALREADY_STARTED: number = 9800005;

export class BackgroundPlayback {
  private static context: common.UIAbilityContext | null = null;
  private static started: boolean = false;
  private static slotInitialized: boolean = false;
  private static agent: WantAgent | null = null;

  static setContext(context: common.UIAbilityContext): void {
    BackgroundPlayback.context = context;
  }

  static async start(songTitle: string, songArtist: string, isPlaying: boolean): Promise<void> {
    if (BackgroundPlayback.context === null) {
      Logger.warn('BackgroundPlayback', 'start skipped: missing context');
      return;
    }
    await BackgroundPlayback.ensureNotificationSlot();
    await BackgroundPlayback.ensureBackgroundTask();
    await BackgroundPlayback.publishNotification(songTitle, songArtist, isPlaying);
  }

  static async update(songTitle: string, songArtist: string, isPlaying: boolean): Promise<void> {
    if (!BackgroundPlayback.started || BackgroundPlayback.context === null) {
      return;
    }
    await BackgroundPlayback.publishNotification(songTitle, songArtist, isPlaying);
  }

  static async stop(): Promise<void> {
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
    try {
      await notificationManager.cancel(NOTIFICATION_ID);
    } catch (err) {
      Logger.warn('BackgroundPlayback', `cancel notification failed: ${(err as Error).message}`);
    }
  }

  static async release(): Promise<void> {
    await BackgroundPlayback.stop();
    BackgroundPlayback.agent = null;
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

  private static async publishNotification(songTitle: string, songArtist: string, isPlaying: boolean): Promise<void> {
    // 文案 i18n：从 AppScope/resources/base/element/string.json 读取；缺资源时降级到当前字符串（兜底保持行为）。
    const fallbackTitle: string = 'Sonar';
    const fallbackArtist: string = '未知歌手';
    const fallbackPlaying: string = '正在播放';
    const fallbackPaused: string = '已暂停播放';
    const title: string = songTitle.length > 0
      ? songTitle
      : BackgroundPlayback.resolveString('notification_unknown_title', fallbackTitle);
    const text: string = songArtist.length > 0
      ? songArtist
      : BackgroundPlayback.resolveString('notification_unknown_artist', fallbackArtist);
    const hint: string = isPlaying
      ? BackgroundPlayback.resolveString('notification_status_playing', fallbackPlaying)
      : BackgroundPlayback.resolveString('notification_status_paused', fallbackPaused);
    const request: notificationManager.NotificationRequest = {
      id: NOTIFICATION_ID,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: {
          title,
          text,
          additionalText: hint
        }
      },
      deliveryTime: Date.now(),
      showDeliveryTime: true,
      tapDismissed: false
    };
    try {
      await notificationManager.publish(request);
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
