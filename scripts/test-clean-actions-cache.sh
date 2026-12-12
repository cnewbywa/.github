#!/usr/bin/env bash
# Tests clean-actions-cache.sh with a gh that answers from here and writes down what it deletes.
set -euo pipefail

cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
failures=0

check() { # <what> <expected> <got>
  if [[ $3 == "$2" ]]; then
    echo "ok   $1"
  else
    echo "FAIL $1: expected '$2', got '$3'"
    failures=$((failures + 1))
  fi
}

mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'F'
#!/usr/bin/env bash
case "$*" in
  *"-X DELETE"*) echo "${4##*/}" >>"$FAKE_DELETED" ;;
  *actions/caches*) [[ -z ${FAKE_FAIL_CACHES:-} ]] || exit 1; cat "$FAKE_CACHES" ;;
  *pulls*) [[ -z ${FAKE_FAIL_PULLS:-} ]] || exit 1; cat "$FAKE_PULLS" ;;
esac
F
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" FAKE_DELETED="$tmp/deleted" FAKE_CACHES="$tmp/caches" FAKE_PULLS="$tmp/pulls"

hash=$(printf 'a%.0s' {1..64})
cache() { # <id> <ref> <key> <day>
  printf '{"id":%s,"ref":"%s","key":"%s","created_at":"2026-12-%sT00:00:00Z","size_in_bytes":1048576}\n' "$@"
}
main=refs/heads/main
{
  cache 1 $main cache-trivy-2026-12-09 09
  cache 2 $main cache-trivy-2026-12-10 10
  cache 3 $main cache-trivy-2026-12-11 11
  cache 4 $main "maven-repo-Linux-2026-11-$hash" 01
  cache 5 $main "maven-repo-Linux-2026-12-$hash" 05
  cache 6 $main "maven-repo-Linux-2026-12-${hash/a/b}" 07
  cache 7 $main "maven-native-Linux-X64-2026-12-$hash" 02
  cache 8 $main "maven-native-Linux-ARM64-2026-12-$hash" 02
  cache 9 $main "setup-java-Linux-x64-maven-$hash" 01
  cache 10 refs/pull/7/merge "maven-repo-Linux-2026-12-$hash" 06
  cache 11 refs/pull/8/merge "maven-repo-Linux-2026-12-$hash" 06
} >"$FAKE_CACHES"

# run [options]: the ids deleted, sorted
run() {
  : >"$FAKE_DELETED"
  bash scripts/clean-actions-cache.sh owner/repo "$@" >"$tmp/out" 2>&1 || echo "exit $?" >>"$FAKE_DELETED"
  sort -n "$FAKE_DELETED" | paste -sd' ' -
}

echo 8 >"$FAKE_PULLS" # pull request 8 is open, 7 is not
# Trivy keeps one; maven-repo on main keeps two of three; the closed pull request loses its cache.
check "what nothing will use is deleted" "1 2 4 10" "$(run)"
check "and counted" "deleted 4 caches, 4 MB" "$(tail -n 1 "$tmp/out")"

check "a dry run deletes nothing" "" "$(run --dry-run)"
check "but says what it would" "would delete 4 caches, 4 MB" "$(tail -n 1 "$tmp/out")"

: >"$FAKE_PULLS"
check "with no open pull request, all their caches go" "1 2 4 10 11" "$(run)"

check "a failed list of pull requests deletes nothing" "exit 1" "$(FAKE_FAIL_PULLS=1 run)"
check "a failed list of caches deletes nothing" "exit 1" "$(FAKE_FAIL_CACHES=1 run)"
check "an unknown option deletes nothing" "exit 1" "$(run --force)"

: >"$FAKE_CACHES"
check "no caches, nothing to do" "" "$(run)"

if [[ $failures -gt 0 ]]; then
  echo "$failures check(s) failed" >&2
  exit 1
fi
