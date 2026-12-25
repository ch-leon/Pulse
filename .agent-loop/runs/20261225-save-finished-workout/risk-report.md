# Risk: PR #159

High. The change touches `supabase/` and `scripts/`. The function runs as its caller, under the normal access rules, and signed-out callers can't run it. Merging performs no outward action. Applying migration 0030 to the live project is one, and needs Leon's approval.
