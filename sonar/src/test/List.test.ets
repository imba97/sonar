import deferredWritesTest from './DeferredWrites.test';
import localUnitTest from './LocalUnit.test';
import mediaCacheSnapshotTest from './MediaCacheSnapshot.test';
import playbackSelectionTest from './PlaybackSelection.test';

export default function testsuite() {
  localUnitTest();
  deferredWritesTest();
  mediaCacheSnapshotTest();
  playbackSelectionTest();
}
