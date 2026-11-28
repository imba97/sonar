import { PlaybackMode } from './PlaybackSnapshot';
import { ShuffleController } from './ShuffleController';

export interface PlaybackNavResult {
  index: number;
  shuffleCursor: number;
  reshuffleOrder: number[] | null;
  sourceOrder?: number[];
  roundChange?: 'forward' | 'backward';
}

export function resolveQueuedPlayback(
  queueSize: number,
  currentIndex: number,
  mode: PlaybackMode,
  shuffleOrder: number[],
  shuffleCursor: number,
  index: number
): PlaybackNavResult {
  if (mode !== 'random') {
    return { index, shuffleCursor: 0, reshuffleOrder: null };
  }
  if (shuffleOrder[shuffleCursor + 1] === index) {
    return { index, shuffleCursor: shuffleCursor + 1, reshuffleOrder: null };
  }
  const order: number[] = shuffleOrder.length > 0 ? shuffleOrder.slice() :
    ShuffleController.buildShuffleOrder(queueSize, currentIndex);
  order.splice(order.indexOf(index), 1);
  const cursor: number = order.indexOf(currentIndex) + 1;
  order.splice(cursor, 0, index);
  return { index, shuffleCursor: cursor, reshuffleOrder: order, sourceOrder: shuffleOrder };
}

export function resolveNextPlayback(
  queueSize: number,
  currentIndex: number,
  mode: PlaybackMode,
  manual: boolean,
  shuffleOrder: number[],
  shuffleCursor: number,
  nextRound: number[] | null
): PlaybackNavResult {
  if (queueSize <= 1) {
    return { index: 0, shuffleCursor: 0, reshuffleOrder: null };
  }
  if (mode === 'random') {
    if (shuffleOrder.length === 0) {
      const freshOrder: number[] = ShuffleController.buildShuffleOrder(queueSize, currentIndex);
      return {
        index: freshOrder[1],
        shuffleCursor: 1,
        reshuffleOrder: freshOrder,
        sourceOrder: shuffleOrder
      };
    }
    const nextCursor: number = shuffleCursor + 1;
    if (nextCursor >= shuffleOrder.length) {
      const newOrder: number[] = nextRound ?? ShuffleController.buildNextRound(queueSize, currentIndex);
      return {
        index: newOrder[0],
        shuffleCursor: 0,
        reshuffleOrder: newOrder,
        sourceOrder: shuffleOrder,
        roundChange: 'forward'
      };
    }
    return {
      index: shuffleOrder[nextCursor],
      shuffleCursor: nextCursor,
      reshuffleOrder: null
    };
  }
  if (!manual && mode === 'singleLoop') {
    return { index: currentIndex, shuffleCursor: 0, reshuffleOrder: null };
  }
  let nextIndex: number = currentIndex + 1;
  if (nextIndex >= queueSize) {
    nextIndex = 0;
  }
  return { index: nextIndex, shuffleCursor: 0, reshuffleOrder: null };
}

export function resolvePreviousPlayback(
  queueSize: number,
  currentIndex: number,
  mode: PlaybackMode,
  shuffleOrder: number[],
  shuffleCursor: number,
  previousRound: number[] | null
): PlaybackNavResult {
  if (queueSize <= 1) {
    return { index: 0, shuffleCursor: 0, reshuffleOrder: null };
  }
  if (mode === 'random') {
    if (shuffleCursor > 0) {
      const prevCursor: number = shuffleCursor - 1;
      return { index: shuffleOrder[prevCursor], shuffleCursor: prevCursor, reshuffleOrder: null };
    }
    if (previousRound === null) {
      return { index: currentIndex, shuffleCursor: 0, reshuffleOrder: null };
    }
    const prevCursor: number = previousRound.length - 1;
    return {
      index: previousRound[prevCursor],
      shuffleCursor: prevCursor,
      reshuffleOrder: previousRound,
      sourceOrder: shuffleOrder,
      roundChange: 'backward'
    };
  }
  let prevIndex: number = currentIndex - 1;
  if (prevIndex < 0) {
    prevIndex = queueSize - 1;
  }
  return { index: prevIndex, shuffleCursor: 0, reshuffleOrder: null };
}
