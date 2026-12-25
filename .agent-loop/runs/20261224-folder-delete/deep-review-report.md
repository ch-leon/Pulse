# Deep review: PR #135

Two independent reviewers read the change. The second held it: after a failed login refresh the server answers with no rows, so a full folder counted as empty and would have been deleted without a warning.

The count now needs a valid login for each page, and fails if the folder isn't in the answer. Both reviewers passed that version, `7cf7f22`. The merged commit only added the newest `main`. #140 covers the same login problem in the rest of the app.
