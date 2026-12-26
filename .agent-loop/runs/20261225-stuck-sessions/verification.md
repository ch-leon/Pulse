# Verification: PR #148

Recorded after the merge.

- `build-test` and `migration-checks` passed on `d5c5c73`, the commit that was merged: 967 unit and 102 UI tests, none failed.
- The merged result of #138, #139, #148 and #151 is identical to a combined copy tested before merging: 892 tests on Linux and 23 against the real Supabase client, none failed.
- Ten deliberate breakages, including the old behaviour, each make a test fail.
- The database refusal and the save without a link were checked on a local database with all migrations.
