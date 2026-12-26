# Verification: PR #138

Recorded after the merge.

- `build-test` and `migration-checks` passed on `b794b40`, the commit that was merged: 978 unit and 103 UI tests, none failed.
- The merged result of #138, #139, #148 and #151 is identical to a combined copy tested before merging: 892 tests on Linux and 23 against the real Supabase client, none failed.
- The tests check what the live repository sends for a new workout, an existing one, a single setting and a deleted workout.
