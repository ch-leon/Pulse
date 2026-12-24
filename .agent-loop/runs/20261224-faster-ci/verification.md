# Verification: PR #136

Recorded after the merge.

- Every check passed on `baa17f5`, the commit that was merged.
- The groups ran 37, 28 and 38 UI tests in 24, 24 and 21 minutes. Together these are the same 103 tests as a full build, each once. Group 3 also ran all 958 unit tests.
- On the commit before, group 2 never got a Mac, twice, and `build-test` failed as it should.
- Not shown yet: that a change to documentation alone skips the simulator.
