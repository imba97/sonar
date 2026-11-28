import { UIContext } from '@kit.ArkUI';
import { Song } from '../../api/SubsonicTypes';
import { AuthStore, SavedAuth } from '../../auth/AuthStore';
import { SongCache } from '../../cache/SongCache';
import { SongCacheStore } from '../../cache/SongCacheStore';
import { SongCacheRemoval, SongCacheStatus, SongDownloadRequest } from '../../cache/SongCacheTypes';
import { ToastUtil } from '../../common/ToastUtil';

export function observeSongCacheStatus(id: string, listener: (status: SongCacheStatus) => void): () => void {
  const update = (): void => listener(SongCache.getStatus(id));
  update();
  return SongCacheStore.subscribeSong(id, update);
}

export function songCacheStatusLabel(status: SongCacheStatus): string {
  switch (status) {
    case 'queued': return '排队中';
    case 'downloading': return '下载中';
    case 'saving': return '正在保存';
    case 'cached': return '临时缓存';
    case 'saved': return '已保留离线';
    default: return '未缓存';
  }
}

export function songCacheActionLabel(status: SongCacheStatus): string {
  switch (status) {
    case 'queued':
    case 'downloading': return '取消下载';
    case 'saving': return songCacheStatusLabel(status);
    case 'cached': return '保留离线';
    case 'saved': return '移除离线缓存';
    default: return '下载到本地';
  }
}

export async function applySongCacheAction(context: UIContext, song: Song, owner: SavedAuth | null,
  status: SongCacheStatus, fallbackCoverArtId: string): Promise<void> {
  if (owner === null || owner !== AuthStore.getInstance().getCredentials()) {
    return;
  }
  switch (status) {
    case 'queued':
    case 'downloading':
      if (SongCache.cancelManualDownload(song.id)) {
        ToastUtil.showInContext(context, `已取消下载：${song.title}`);
      }
      return;
    case 'saving':
      return;
    case 'saved':
      await removeSongDownload(context, song, owner);
      return;
    default:
      await requestSongDownload(context, song, owner, fallbackCoverArtId);
  }
}

async function requestSongDownload(context: UIContext, song: Song, owner: SavedAuth,
  fallbackCoverArtId: string): Promise<void> {
  const request: SongDownloadRequest = SongCache.requestDownload(song, fallbackCoverArtId);
  switch (request.state) {
    case 'cached':
      break;
    case 'inProgress':
      ToastUtil.showInContext(context, `歌曲正在处理：${song.title}`);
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
    const action: string = request.state === 'cached' ? '已保留离线' : '下载完成';
    ToastUtil.showInContext(context, `${action}：${song.title}`);
  } else if (outcome === 'saveFailed') {
    ToastUtil.showInContext(context, `离线保存失败，可重试：${song.title}`);
  } else if (outcome === 'failed') {
    ToastUtil.showInContext(context, `下载失败，可重试：${song.title}`);
  } else if (outcome === 'cacheFull') {
    ToastUtil.showInContext(context, `缓存空间不足：${song.title}`);
  }
}

export async function removeSongDownload(context: UIContext, song: Song, owner: SavedAuth | null): Promise<void> {
  if (owner === null || owner !== AuthStore.getInstance().getCredentials()) {
    return;
  }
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
