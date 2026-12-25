# Deep review: PR #136

Two independent reviewers read the change. One found two ways the first version could pass without testing the app: a pull request pointed at `main` after its build, and Markdown files inside the app folders. Both were fixed, and both reviewers passed the result.

The merged commit, `baa17f5`, only added the newest `main` to the version they read. The change itself is the same.
