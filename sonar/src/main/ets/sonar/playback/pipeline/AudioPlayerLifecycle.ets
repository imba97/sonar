import { media } from '@kit.MediaKit';
import { Logger } from '../../common/Logger';

export function muteRetiringAudioPlayer(player: media.AVPlayer): void {
  try {
    if (player.state === 'playing' || player.state === 'prepared' || player.state === 'paused') {
      player.setVolume(0);
    }
  } catch (err) {
    Logger.warn('AudioPlayerLifecycle', `mute failed: ${(err as Error).message}`);
  }
}

export async function releaseAudioPlayer(player: media.AVPlayer): Promise<void> {
  try {
    if (player.state !== 'released') {
      await player.release();
    }
  } catch (err) {
    Logger.warn('AudioPlayerLifecycle', `release failed: ${(err as Error).message}`);
  }
}
