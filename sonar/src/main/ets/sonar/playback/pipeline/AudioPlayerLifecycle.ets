import { fileIo } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { Logger } from '../../common/Logger';

export function attachLocalAudioSource(player: media.AVPlayer, path: string): fileIo.File {
  const file: fileIo.File = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
  try {
    player.fdSrc = { fd: file.fd, offset: 0, length: fileIo.statSync(file.fd).size };
    return file;
  } catch (err) {
    closeLocalAudioSource(file);
    throw err as Error;
  }
}

export function closeLocalAudioSource(file: fileIo.File): void {
  try {
    fileIo.closeSync(file);
  } catch (err) {
    Logger.warn('AudioPlayerLifecycle', `close failed: ${(err as Error).message}`);
  }
}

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
