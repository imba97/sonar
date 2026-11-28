import { PlaybackDisplayState } from '../../playback/PlaybackSnapshot';

interface PlaybackControlAppearance {
  label: string;
  icon: Resource;
}

export function playbackControlAppearance(playback: PlaybackDisplayState): PlaybackControlAppearance {
  if (playback.hasFailed()) {
    return { label: '重试播放', icon: $r('app.media.ic_refresh_rounded') };
  }
  return playback.playRequested ?
    { label: '暂停', icon: $r('app.media.cb_pause') } : { label: '播放', icon: $r('app.media.cb_play') };
}

export function playbackStatusText(playback: PlaybackDisplayState): string {
  if (playback.hasFailed()) {
    return playback.localOnly ? '离线歌曲无法播放' : '播放失败';
  }
  if (playback.isBuffering) {
    return '正在缓冲';
  }
  return playback.phase === 'loading' ? '正在加载' : '';
}
