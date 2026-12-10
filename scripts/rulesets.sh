#!/usr/bin/env bash
# Applies the same branch rules and merge settings to every project repository.
# Dry run by default; pass --apply to change GitHub.
set -euo pipefail

OWNER=${OWNER:-cnewbywa}
NAME=default-branch
# An explicit list: platform-plans is a mirror that is pushed to directly.
REPOS=(.github micronaut-platform spring-platform frontend media-workers
  contracts system-tests deploy identity infra-aws ai-skills)

# Required status check names per repository, one per line. Keep in step with the
# job names in each repository's CI workflow; a repository without any is skipped.
declare -A CHECKS=(
  [.github]=$'lint\ncodeql / analyze (actions)\ndependency-review / review\nsonar / analyze\ntitle / check'
  [micronaut-platform]=$'repo / checks\nscripts\ntest / test\ncodeql / analyze (java-kotlin)\ncodeql / analyze (actions)\ndependency-review / review\ntitle / check'
  [contracts]=$'repo / checks\ntest / test\nsonar / analyze\ncodeql / analyze (javascript-typescript)\ncodeql / analyze (actions)\ndependency-review / review\ntitle / check'
  [system-tests]=$'repo / checks\ne2e\nsonar / analyze\ncodeql / analyze (javascript-typescript)\ncodeql / analyze (actions)\ndependency-review / review\ntitle / check'
  [ai-skills]=$'repo / checks\nskills\nsonar / analyze\ncodeql / analyze (python)\ncodeql / analyze (actions)\ndependency-review / review\ntitle / check'
  [deploy]=$'repo / checks\nvalidate\ncodeql / analyze (actions)\ntitle / check'
  [identity]=$'repo / checks\nvalidate\ncodeql / analyze (actions)\ntitle / check'
  [frontend]=$'repo / checks\ncodeql / analyze (actions)\ndependency-review / review\ntitle / check'
  [media-workers]=$'repo / checks\ncodeql / analyze (actions)\ndependency-review / review\ntitle / check'
  [spring-platform]=$'repo / checks\ncodeql / analyze (actions)\ndependency-review / review\ntitle / check'
  [infra-aws]=$'repo / checks\ncodeql / analyze (actions)\ndependency-review / review\ntitle / check'
)

command -v jq >/dev/null || { echo "jq is required: sudo apt install jq" >&2; exit 1; }

APPLY=0
case ${1:-} in
  --apply) APPLY=1 ;;
  "") ;;
  *) echo "usage: $0 [--apply]" >&2; exit 2 ;;
esac

ruleset() {
  jq -n --arg name "$NAME" --arg checks "$1" '
    ($checks | split("\n") | map(select(length > 0) | {context: .})) as $required
    | {
        name: $name,
        target: "branch",
        enforcement: "active",
        conditions: {ref_name: {include: ["~DEFAULT_BRANCH"], exclude: []}},
        rules: ([
          {type: "deletion"},
          {type: "non_fast_forward"},
          {type: "required_linear_history"},
          {type: "required_signatures"},
          {type: "pull_request", parameters: {
            required_approving_review_count: 0,
            dismiss_stale_reviews_on_push: false,
            require_code_owner_review: false,
            require_last_push_approval: false,
            required_review_thread_resolution: false
          }}
        ] + (if ($required | length) > 0 then [{type: "required_status_checks", parameters: {
            strict_required_status_checks_policy: false,
            required_status_checks: $required
          }}] else [] end))
      }'
}

missing=0
for repo in "${REPOS[@]}"; do
  checks=${CHECKS[$repo]:-}
  if [[ -z $checks ]]; then
    missing=1
  fi
  if ((!APPLY)); then
    printf '%s: required checks: %s\n' "$repo" "${checks:-(none yet)}"
    continue
  fi
  if [[ -z $checks ]]; then
    printf '%s: skipped, no required checks listed\n' "$repo"
    continue
  fi
  # Squash only: GitHub does not sign rebase merges, and merge commits break linear history.
  gh api -X PATCH "repos/$OWNER/$repo" -F allow_squash_merge=true -F allow_merge_commit=false \
    -F allow_rebase_merge=false -F delete_branch_on_merge=true --silent \
    -f squash_merge_commit_title=PR_TITLE -f squash_merge_commit_message=PR_BODY \
    -F allow_auto_merge=true # for Renovate's patch updates; required checks still apply
  id=$(gh api "repos/$OWNER/$repo/rulesets" --jq ".[] | select(.name == \"$NAME\") | .id")
  if [[ -n $id ]]; then
    ruleset "$checks" | gh api -X PUT "repos/$OWNER/$repo/rulesets/$id" --input - --silent
  else
    ruleset "$checks" | gh api -X POST "repos/$OWNER/$repo/rulesets" --input - --silent
  fi
  printf '%s: applied\n' "$repo"
done

if ((!APPLY)); then
  echo
  echo "Rules (dry run, nothing changed):"
  ruleset "example check" | jq -r '.rules[].type'
  ((!missing)) || echo "Repositories without required checks are skipped by --apply."
fi
