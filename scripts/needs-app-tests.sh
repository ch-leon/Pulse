#!/usr/bin/env bash
#
# needs-app-tests.sh: reads changed file paths on stdin, one per line, and prints
# "true" unless every one is documentation. No paths at all also prints "true", so
# a mistake in working out the changes runs the tests rather than skipping them.
#
set -euo pipefail

files=$(cat)
if [ -z "$files" ] || grep -qvE '^(docs|\.agent-loop)/|\.md$' <<<"$files"; then
  echo true
else
  echo false
fi
