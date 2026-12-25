# Verification: PR #155

Recorded after the merge.

- `build-test` and `migration-checks` passed on `f37bb86`, the commit that was merged: 1,103 tests, none failed. One of the three test groups passed on its second run, because GitHub had no Mac for the first.
- #154 was merged first and is not in that build. The two change different files.
- The migration check signed in with the build's token and was not rate limited.
