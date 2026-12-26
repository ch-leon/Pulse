# Verification: PR #139

Recorded after the merge.

- `build-test` and `migration-checks` passed on `888b71d`, the commit that was merged: 976 unit and 103 UI tests, none failed.
- The merged result of #138, #139, #148 and #151 is identical to a combined copy tested before merging: 892 tests on Linux and 23 against the real Supabase client, none failed.
- Removing each of twelve protections makes a test fail.
- The fix that keeps a typed weight in its unit is in the screens, so no test covers it. It was checked in review and has not been tried on a device.
