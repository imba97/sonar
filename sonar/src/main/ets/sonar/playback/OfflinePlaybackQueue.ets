import { Song } from '../api/SubsonicTypes';
import { SongCache } from '../cache/SongCache';

export interface PlaybackQueueSelection {
  songs: Song[];
  index: number;
}

export class OfflineFileMissingError extends Error {
  constructor() {
    super('The selected offline audio file is missing');
  }
}

export async function offlinePlaybackSelection(songs: Song[], index: number): Promise<PlaybackQueueSelection> {
  const selectedId: string | undefined = songs[index]?.id;
  const available: Song[] = await SongCache.playableOfflineSongs(songs);
  const selected: number = available.findIndex((song: Song): boolean => song.id === selectedId);
  if (selected < 0 || !SongCache.isComplete(available[selected].id)) {
    throw new OfflineFileMissingError();
  }
  return { songs: available, index: selected };
}
