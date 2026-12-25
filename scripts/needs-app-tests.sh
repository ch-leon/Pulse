#!/usr/bin/env bash
#
# needs-app-tests.sh: reads changed file paths on stdin, one per line, and prints
# "false" only when every one is documentation: anything in docs/ or .agent-loop/,
# or a Markdown file at the top of the repo. Markdown inside the app folders counts
# as an app change, because XcodeGen bundles it. No paths at all prints "true".
#
set -euo pipefail

files=$(cat)
others=$(grep -vE '^(docs|\.agent-loop)/|^[^/]+\.md$' <<<"$files") || [ $? -eq 1 ]   # 1 is "no match"
if [ -n "$files" ] && [ -z "$others" ]; then echo false; else echo true; fi
