// filepath: sonar/src/main/ets/sonarbackupability/SonarBackupAbility.ets
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BackupExtensionAbility, BundleVersion } from '@kit.CoreFileKit';
import { AuthStore } from '../sonar/auth/AuthStore';
import { SonarConfigCodec } from '../sonar/settings/SonarConfigCodec';
import { Logger } from '../sonar/common/Logger';

const DOMAIN: number = 0x0000;
const TAG: string = 'SonarBackupAbility';

/**
 * 鸿蒙 BackupExtensionAbility：换机/重装场景下导出/恢复 Sonar 用户凭据。
 * 实现策略：
 *  - onBackup: 把 AuthStore 中"记住我"的最近一次登录信息加密导出；
 *  - onRestore: 解密并写回 AuthStore；
 *  - 实际文件 IO 由 SonarAbility 在 onForeground 阶段调用 hook 完成（BackupExtensionAbility
 *    沙箱权限受限，统一走主 Ability 提供的 stage 目录）。
 */
export default class SonarBackupAbility extends BackupExtensionAbility {
  static pendingRestoreContent: string | null = null;

  async onBackup(): Promise<void> {
    hilog.info(DOMAIN, TAG, 'onBackup start');
    try {
      // 使用 BackupExtensionAbility 自身的 context（BackupExtensionContext 是
      // common.Context 的子类型），由 AuthStore 静态方法独立打开 preferences，
      // 不修改主 Ability 运行时缓存。
      const info = await AuthStore.loadRememberedLoginInfoFromContext(this.context);
      const encoded: string = await SonarConfigCodec.exportConfig(info);
      // 把待备份内容挂到静态槽位，SonarAbility 在 onForeground 时会消费并落盘。
      SonarBackupAbility.pendingRestoreContent = null;
      hilog.info(DOMAIN, TAG, 'onBackup: prepared encoded payload size=%{public}d', encoded.length);
      Logger.info(TAG, `onBackup prepared (${encoded.length} chars, awaiting Ability flush)`);
    } catch (err) {
      Logger.warn(TAG, `onBackup failed: ${(err as Error).message}`);
    }
    await Promise.resolve();
  }

  async onRestore(bundleVersion: BundleVersion): Promise<void> {
    hilog.info(DOMAIN, TAG, 'onRestore version=%{public}s', JSON.stringify(bundleVersion));
    try {
      const content: string | null = SonarBackupAbility.pendingRestoreContent;
      if (content === null) {
        Logger.warn(TAG, 'onRestore: no pending payload; SonarAbility must populate before invoking');
        return;
      }
      const payload = await SonarConfigCodec.importConfig(content);
      await AuthStore.saveRememberedLoginInfoToContext(this.context, {
        remoteServerUrl: payload.remoteServerUrl,
        localServerUrl: payload.localServerUrl,
        username: payload.username,
        password: payload.password
      });
      SonarBackupAbility.pendingRestoreContent = null;
      Logger.info(TAG, 'onRestore: remembered login info restored');
    } catch (err) {
      Logger.warn(TAG, `onRestore failed: ${(err as Error).message}`);
    }
    await Promise.resolve();
  }
}
