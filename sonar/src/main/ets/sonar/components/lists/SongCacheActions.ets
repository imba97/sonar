import { UIContext } from '@kit.ArkUI';
import { Song } from '../../api/SubsonicTypes';
import { AuthStore, SavedAuth } from '../../auth/AuthStore';
import { SongCache } from '../../cache/SongCache';
import { SongCacheRemoval, SongDownloadRequest } from '../../cache/SongCacheTypes';
import { ToastUtil } from '../../common/ToastUtil';

export async function requestSongDownload(context: UIContext, song: Song, owner: SavedAuth): Promise<void> {
  const request: SongDownloadRequest = SongCache.requestDownload(song.id);
  switch (request.state) {
    case 'cached':
      ToastUtil.showInContext(context, `已在缓存中：${song.title}`);
      return;
    case 'inProgress':
      ToastUtil.showInContext(context, `已在下载队列中：${song.title}`);
      return;
    case 'unavailable':
      ToastUtil.showInContext(context, '暂时无法下载，请稍后重试');
      return;
    case 'queued':
      ToastUtil.showInContext(context, `已加入下载：${song.title}`);
      break;
  }
  const outcome = await request.completion;
  if (owner !== AuthStore.getInstance().getCredentials()) {
    return;
  }
  if (outcome === 'completed') {
    ToastUtil.showInContext(context, `下载完成：${song.title}`);
  } else if (outcome === 'failed') {
    ToastUtil.showInContext(context, `下载失败，可在菜单重试：${song.title}`);
  } else if (outcome === 'cacheFull') {
    ToastUtil.showInContext(context, `缓存空间不足：${song.title}`);
  }
}

export async function removeSongDownload(context: UIContext, song: Song, owner: SavedAuth): Promise<void> {
  const result: SongCacheRemoval = await SongCache.removeDownloaded(song.id);
  if (owner !== AuthStore.getInstance().getCredentials()) {
    return;
  }
  switch (result) {
    case 'removed':
      ToastUtil.showInContext(context, `已移除离线缓存：${song.title}`);
      return;
    case 'missing':
      ToastUtil.showInContext(context, '离线缓存已不存在');
      return;
    case 'inUse':
      ToastUtil.showInContext(context, '曲目正在使用，切换歌曲后可移除缓存');
      return;
    default:
      ToastUtil.showInContext(context, '移除离线缓存失败，请重试');
  }
}
