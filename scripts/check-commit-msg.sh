#!/usr/bin/env bash
# Checks that a commit message follows Conventional Commits.
set -euo pipefail

subject=$(grep -v '^#' "$1" | head -n 1)
types='build|chore|ci|docs|feat|fix|perf|refactor|revert|style|test'

if [[ $subject =~ ^($types)(\([a-z0-9._-]+\))?!?:\ .+ ]] || [[ $subject =~ ^(Merge|Revert|fixup!|squash!)\  ]]; then
  exit 0
fi
printf 'Not a Conventional Commit: %s\nExpected: type(scope): summary, with type one of %s\n' \
  "$subject" "${types//|/, }" >&2
exit 1
