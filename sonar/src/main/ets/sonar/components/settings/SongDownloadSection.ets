import { SongCache } from '../../cache/SongCache';
import { ManualSongDownloadTask } from '../../cache/SongCacheTypes';
import { ToastUtil } from '../../common/ToastUtil';
import { UiTokens } from '../../ui/tokens/UiTokens';
import { CardContainer } from '../layout/CardContainer';
import { songCacheStatusLabel } from '../lists/SongCacheActions';

@Component
export struct SongDownloadSection {
  @StorageProp('songManualDownloads') private tasks: ManualSongDownloadTask[] = [];

  private cancel(task: ManualSongDownloadTask): void {
    if (SongCache.cancelManualDownload(task.songId, task.taskId)) {
      ToastUtil.show(this, `已取消下载：${task.title || '未知曲目'}`);
    }
  }

  @Builder
  private buildTask(task: ManualSongDownloadTask) {
    Row({ space: 12 }) {
      Column({ space: 4 }) {
        Text(task.title || '未知曲目')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(task.phase === 'saving' ? '正在保存' : songCacheStatusLabel(task.phase))
          .fontSize(13)
          .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (task.phase !== 'saving') {
        Button('取消下载')
          .constraintSize({ minHeight: 44 })
          .padding({ left: 14, right: 14 })
          .fontSize(14)
          .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
          .backgroundColor(UiTokens.COLOR_PRIMARY_SOFT_BG)
          .flexShrink(0)
          .onClick((): void => this.cancel(task))
      }
    }
    .width('100%')
  }

  build() {
    if (this.tasks.length > 0) {
      Column({ space: UiTokens.SECTION_GAP }) {
        Text('下载任务')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
          .width('100%')

        CardContainer() {
          Column({ space: 8 }) {
            ForEach(this.tasks, (task: ManualSongDownloadTask) => {
              this.buildTask(task)
            }, (task: ManualSongDownloadTask): string => `${task.taskId}:${task.phase}`)
          }
          .width('100%')
        }
      }
      .width('100%')
    }
  }
}
