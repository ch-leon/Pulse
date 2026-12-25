# Verification: PR #151

Recorded after the merge.

- `build-test` and `migration-checks` passed on `855338b`, the commit that was merged: 975 unit and 103 UI tests, none failed.
- The merged result of #138, #139, #148 and #151 is identical to a combined copy tested before merging: 892 tests on Linux and 23 against the real Supabase client, none failed.
- Three deliberate breakages, including the old behaviour, each make a test fail.
- Left as it is: a revoked login still tells the person to check the connection.
