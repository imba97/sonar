import { avSession } from '@kit.AVSessionKit';
import { image } from '@kit.ImageKit';
import { NowPlayingTrack, PlaybackDisplayState } from './PlaybackSnapshot';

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

export function toAVPlaybackState(display: PlaybackDisplayState): avSession.PlaybackState {
  if (display.isBuffering) {
    // The system media panel can keep advancing its clock in PLAYBACK_STATE_BUFFERING.
    return avSession.PlaybackState.PLAYBACK_STATE_PAUSE;
  }
  if (display.phase === 'playing') {
    return avSession.PlaybackState.PLAYBACK_STATE_PLAY;
  }
  if (display.phase === 'loading') {
    return avSession.PlaybackState.PLAYBACK_STATE_PREPARE;
  }
  if (display.hasFailed()) {
    return avSession.PlaybackState.PLAYBACK_STATE_ERROR;
  }
  return avSession.PlaybackState.PLAYBACK_STATE_PAUSE;
}
