# Verification: PR #133

Recorded after the merge.

- `build-test` and `migration-checks` passed on `0d19d70`, the commit that was merged: 960 unit and 102 UI tests.
- `testMovingTheBottomExerciseUpReordersIt` failed once and passed on its retry. It tapped a row that was still moving, on a screen this pull request doesn't change. #107 makes it wait.
- Each main fix has a test that fails without it, apart from the watch sync and the on-screen weight updating by itself, which only the build and the UI test cover.
- Not tried on a device: the watch, and changing time zone with the app open.
