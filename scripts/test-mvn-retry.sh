#!/usr/bin/env bash
# Tests the retry script that the image Dockerfiles carry: it tries again after a failed download
# and only then.
set -euo pipefail

cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
failures=0

check() {
  local what=$1
  shift
  if "$@"; then
    echo "ok   $what"
  else
    echo "FAIL $what"
    failures=$((failures + 1))
  fi
}

# The script sits in each Dockerfile, between the heredoc's opening line and its end.
extract() { sed -n "/<<'EOF'/,/^EOF\$/p" "$1" | sed '1d;$d'; }
extract docker/java-jvm.Dockerfile >"$tmp/jvm"
extract docker/java-native.Dockerfile >"$tmp/native"
check "the JVM and native Dockerfiles carry the same script" cmp -s "$tmp/jvm" "$tmp/native"
check "the script was found" test -s "$tmp/jvm"
retry="$tmp/mvn-retry"
cp "$tmp/jvm" "$retry"
chmod +x "$retry"

# A stand-in for Maven: fails the first N runs with the given message, then succeeds.
cat >"$tmp/fake-mvn" <<'F'
#!/usr/bin/env bash
runs=$(($(cat "$FAKE_COUNT" 2>/dev/null || echo 0) + 1))
echo "$runs" >"$FAKE_COUNT"
if [[ $runs -le $FAKE_FAILS ]]; then
  echo "$FAKE_MESSAGE"
  exit 1
fi
echo "BUILD SUCCESS"
F
chmod +x "$tmp/fake-mvn"

# run <failures> <message>: prints "<exit status> <runs>"
run() {
  export FAKE_COUNT="$tmp/count" FAKE_FAILS=$1 FAKE_MESSAGE=$2 MVN_RETRY_PAUSE=1
  rm -f "$FAKE_COUNT"
  local status=0
  "$retry" "$tmp/fake-mvn" >/dev/null 2>&1 || status=$?
  echo "$status $(cat "$FAKE_COUNT")"
}

check "a build that works runs once" test "$(run 0 x)" = "0 1"
check "a failed download is tried again until it works" \
  test "$(run 2 'Could not transfer artifact org.x:y:pom:1 from/to central (https://repo.maven.apache.org/maven2): status code: 429, reason phrase: Too Many Requests')" = "0 3"
check "the wrapper's own download is tried again" test "$(run 1 'curl: Failed to fetch https://repo.maven.apache.org/maven2/x.zip')" = "0 2"
check "a compile error fails at once" test "$(run 5 '[ERROR] COMPILATION ERROR')" = "1 1"
check "a download that never works gives up after six tries" \
  test "$(run 99 'Could not transfer artifact a:b:jar:1')" = "1 6"

if [[ $failures -gt 0 ]]; then
  echo "$failures check(s) failed" >&2
  exit 1
fi
