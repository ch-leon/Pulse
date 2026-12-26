# Risk: PR #136

High. The change edits `.github/workflows/ci.yml`, which decides what is tested before a merge. It performs no outward action and has no migration. `scripts/` now counts as high risk too, because the workflow relies on two scripts there.
