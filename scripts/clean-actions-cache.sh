#!/usr/bin/env bash
# Deletes the GitHub Actions caches of a repository that nothing will use again, so that the ones in
# use are not pushed out of the 10 GB that a repository gets.
# usage: clean-actions-cache.sh <owner/repository> [--dry-run]
#
# Deleted: the caches of pull requests that are no longer open, and on every ref all but the newest
# ones of a family (a key without its month, date and file hash): two of them, and one of Trivy's
# database, which is a gigabyte a day. A cache only saves time: deleting one costs a slower run.
set -euo pipefail

repo=${1:?usage: clean-actions-cache.sh <owner/repository> [--dry-run]}
dry_run=${2:-}
[[ -z $dry_run || $dry_run == --dry-run ]] || { echo "unknown option: $dry_run" >&2; exit 1; }

# Assigned one by one: a failed request must stop here. An empty answer for the open pull requests
# would make every one of them look closed.
caches=$(gh api --paginate "repos/$repo/actions/caches?per_page=100" --jq '.actions_caches[]')
open=$(gh api --paginate "repos/$repo/pulls?state=open&per_page=100" --jq '.[].number')

# shellcheck disable=SC2016 # $open and the like are jq's
doomed=$(jq -rs --argjson open "$(jq -s . <<<"$open")" '
  def family: .key | sub("-[0-9a-f]{40,}$"; "") | sub("-[0-9]{4}-[0-9]{2}(-[0-9]{2})?$"; "");
  def of_closed_pr:
    (.ref | split("/")) as $part
    | (.ref | test("^refs/pull/[0-9]+/merge$")) and (($open | index($part[2] | tonumber)) == null);
  (map(select(of_closed_pr))) as $gone
  | (map(select(of_closed_pr | not))
     | group_by([.ref, family])
     | map(sort_by(.created_at) | reverse | .[(if (.[0] | family) == "cache-trivy" then 1 else 2 end):])
     | add // []) as $old
  | ($gone + $old)[]
  | [.id, .size_in_bytes, .ref, .key] | @tsv
' <<<"$caches")

count=0
bytes=0
while IFS=$'\t' read -r id size ref key; do
  [[ -n $id ]] || continue
  echo "$((size / 1048576)) MB  $ref  ${key:0:80}"
  if [[ -z $dry_run ]]; then
    # It may be gone already: GitHub evicts on its own. Not counted then.
    gh api -X DELETE "repos/$repo/actions/caches/$id" >/dev/null || { echo "could not delete cache $id" >&2; continue; }
  fi
  count=$((count + 1))
  bytes=$((bytes + size))
done <<<"$doomed"

verb=deleted
[[ -z $dry_run ]] || verb="would delete"
echo "$verb $count caches, $((bytes / 1048576)) MB"
