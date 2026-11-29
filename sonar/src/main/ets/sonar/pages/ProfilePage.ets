import { CoverCacheStore } from '../cache/CoverCacheStore';
import { SongCacheStore } from '../cache/SongCacheStore';
import { OuterScreenPreviewEntry } from '../components/debug/OuterScreenPreviewEntry';
import { CardContainer } from '../components/layout/CardContainer';
import { SonarPageLayout } from '../components/layout/SonarPageLayout';
import {
  SonarPageLayoutOptions,
  SonarPageRole,
  SonarScrollMode
} from '../ui/layout/SonarPageLayoutOptions';
import { UiTokens } from '../ui/tokens/UiTokens';

@Component
export struct ProfilePage {
  @Consume('appPathStack') appPathStack: NavPathStack;
  @StorageLink('isLoggedIn') isLoggedIn: boolean = false;
  @StorageLink('songCacheUsedBytes') songCacheUsedBytes: number = 0;
  @StorageLink('coverCacheUsedBytes') coverCacheUsedBytes: number = 0;

  private layoutOptions(): SonarPageLayoutOptions {
    return {
      role: SonarPageRole.TAB_ROOT,
      barToneTabIndex: 2,
      scrollMode: SonarScrollMode.SCROLL
    };
  }

  @LocalBuilder
  private buildOption(title: string, description: string, destination: string) {
    CardContainer() {
      Row() {
        Column({ space: 4 }) {
          Text(title)
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
          if (description.length > 0) {
            Text(description)
              .fontSize(12)
              .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Text('›')
          .fontSize(20)
          .fontColor(UiTokens.COLOR_TEXT_TERTIARY)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .onClick((): void => this.appPathStack.pushPathByName(destination, null))
    }
  }

  @LocalBuilder
  buildProfileBody() {
    Column({ space: UiTokens.SECTION_GAP }) {
      this.buildOption('服务器', '连接与登录设置', 'ServerPage')
      if (this.isLoggedIn) {
        this.buildOption('离线歌曲', '已下载和保留的歌曲', 'OfflineSongsPage')
      }
      this.buildOption('缓存设置', this.isLoggedIn ?
        `音乐 ${SongCacheStore.formatBytes(this.songCacheUsedBytes)} · 封面 ${CoverCacheStore.formatBytes(this.coverCacheUsedBytes)}` :
        '管理自动缓存和容量上限', 'CacheSettingsPage')
      this.buildOption('导出配置', '导出服务器登录信息', 'ExportConfigPage')
      OuterScreenPreviewEntry()
    }
    .width('100%')
  }

  build() {
    SonarPageLayout({
      options: this.layoutOptions(),
      content: this.buildProfileBody
    })
  }
}
