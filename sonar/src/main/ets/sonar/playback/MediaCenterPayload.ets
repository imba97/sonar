import { avSession } from '@kit.AVSessionKit';
import { image } from '@kit.ImageKit';
import { NowPlayingTrack, PlaybackSnapshot } from './PlaybackSnapshot';

export function toAVMetadata(track: NowPlayingTrack, cover: image.PixelMap | null): avSession.AVMetadata {
  const metadata: avSession.AVMetadata = {
    assetId: track.id,
    title: track.title,
    artist: track.artist,
    album: track.album,
    duration: track.durationMs
  };
  if (cover !== null) {
    metadata.mediaImage = cover;
  }
  return metadata;
}

export function toAVPlaybackState(snapshot: PlaybackSnapshot): avSession.PlaybackState {
  // AVSession advances position while playing. During rebuffering keep it frozen.
  if (snapshot.isBuffering) {
    return avSession.PlaybackState.PLAYBACK_STATE_PAUSE;
  }
  if (snapshot.phase === 'playing') {
    return avSession.PlaybackState.PLAYBACK_STATE_PLAY;
  }
  if (snapshot.phase === 'loading') {
    return avSession.PlaybackState.PLAYBACK_STATE_PREPARE;
  }
  return avSession.PlaybackState.PLAYBACK_STATE_PAUSE;
}
