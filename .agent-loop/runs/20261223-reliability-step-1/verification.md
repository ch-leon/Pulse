# Verification: PR #130

Recorded after the merge.

- `build-test` and `migration-checks` passed on `3a96777`, the commit that was merged: 934 unit and 101 UI tests, no failures or retries.
- Undoing the fixes for #93, #94, #95 and #98 made their new tests fail.
- Not tested on screen: the unfinished-workout alert and the resume banner's new choices. UI tests use an empty recovery store, so only the logic behind them is covered.
