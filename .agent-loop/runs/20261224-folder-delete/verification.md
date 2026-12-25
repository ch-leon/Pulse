# Verification: PR #135

Recorded after the merge.

- `build-test` and `migration-checks` passed on `233285e`, the commit that was merged: 968 unit and 103 UI tests, none failed.
- Four tests use the real Supabase client with a pretend server. The two about a missing login and a missing folder fail on the first version.
- Left as they are: an automatic retry could still go out without a login (#140), and a folder removed between two pages of more than 250 rows could be missed.
