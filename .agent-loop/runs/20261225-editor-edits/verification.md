# Verification: PR #154

Recorded after the merge.

- `build-test` and `migration-checks` passed on `698b3bc`, the commit that was merged: 1,117 tests, none failed. `main` is identical to it. `migration-checks` first failed on a GitHub rate limit (#153) and passed when run again.
- 905 tests passed on Linux. Each fix has one that fails without it.
- A UI test edits the name, changes a setting, closes the sheet and finds the edit still there.
