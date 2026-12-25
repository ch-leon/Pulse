# Verification: PR #159

Recorded after the merge.

- `build-test` and `migration-checks` passed on `8bac24b`, the commit that was merged: 1,117 tests, none failed. One of the three test groups passed on its second run, because GitHub had no Mac for the first.
- The user-isolation test covers the new function. It passed on Supabase's own Postgres 17 in the build and on a local Postgres 16. It fails when any of 24 checks is taken out.
- The guide's database examples were run as written. The API example has not been tried.
- Migration 0030 is not applied to the live project yet.
