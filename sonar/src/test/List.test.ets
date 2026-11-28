import deferredWritesTest from './DeferredWrites.test';
import localUnitTest from './LocalUnit.test';
import mediaCacheSnapshotTest from './MediaCacheSnapshot.test';

export default function testsuite() {
  localUnitTest();
  deferredWritesTest();
  mediaCacheSnapshotTest();
}
