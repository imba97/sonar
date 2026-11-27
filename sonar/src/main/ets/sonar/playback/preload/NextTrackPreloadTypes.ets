import { Song } from '../../api/SubsonicTypes';
import { PlaybackPhase } from '../PlaybackSnapshot';

export const NEXT_PRELOAD_REMAINING_MS: number = 30_000;

export interface PreloadContext {
  currentSongId: string;
  nextSong: Song;
  remainingMs: number;
  phase: PlaybackPhase;
}

/** 从当前曲 metadata / sink / 队列 duration 推算 remainingMs */
export function resolvePreloadRemainingMs(
  positionMs: number,
  orchestratorDurationMs: number,
  snapshotTrackDurationMs: number,
  queueSongDurationSec: number
): number {
  let durationMs: number = orchestratorDurationMs;
  if (durationMs <= 0 && snapshotTrackDurationMs > 0) {
    durationMs = snapshotTrackDurationMs;
  }
  if (durationMs <= 0 && queueSongDurationSec > 0) {
    durationMs = queueSongDurationSec * 1000;
  }
  return durationMs > 0 ? Math.max(0, durationMs - positionMs) : 0;
}
