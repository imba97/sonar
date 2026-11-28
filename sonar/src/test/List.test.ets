import deferredWritesTest from './DeferredWrites.test';
import localUnitTest from './LocalUnit.test';

export default function testsuite() {
  localUnitTest();
  deferredWritesTest();
}
