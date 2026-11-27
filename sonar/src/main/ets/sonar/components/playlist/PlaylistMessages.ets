import { PlaylistAppendResult } from '../../playback/PlaylistResults';

export const PLAYLIST_UNAVAILABLE: string = '暂时无法操作播放列表，请稍后重试';

export function playlistAppendMessage(result: PlaylistAppendResult, title: string): string {
  if (result === 'unavailable') {
    return PLAYLIST_UNAVAILABLE;
  }
  if (result === 'empty') {
    return '暂无曲目';
  }
  if (result === 0) {
    return `曲目已在播放列表中：${title}`;
  }
  return `已添加 ${result} 首到播放列表：${title}`;
}
