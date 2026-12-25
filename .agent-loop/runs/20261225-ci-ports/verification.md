# Verification: PR #162

Recorded after the merge.

- `build-test` and `migration-checks` passed on `2c5ea68`, the commit that was merged: 1,117 tests, none failed. Two of the three test groups passed on their second run, because GitHub had no Mac for the first.
- A small Linux test shows that an outgoing connection on 54322 causes the error seen on #160, and that reserved ports are no longer given to outgoing connections. The build log doesn't say what held the port.
