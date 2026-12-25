# Deep review: PR #162

Two independent reviewers passed `0435348`. Both noted that a connection opened before the step could still hold a port. `2c5ea68` moves the step to the start of the job, and they have not read it again.
