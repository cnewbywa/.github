#!/usr/bin/env bash
# Tests the retry script (scripts/mvn-retry.sh, which the image Dockerfiles carry a copy of): it tries
# again after a failed download that may work the next time, and only then.
set -euo pipefail

cd "$(dirname "$0")/.."
# Nothing of the developer's own may change what the script does.
unset MAVEN_ARGS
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

# The Dockerfiles cannot reach this repository's scripts, so each carries a copy, between the
# heredoc's opening line and its end.
extract() { sed -n "/<<'EOF'/,/^EOF\$/p" "$1" | sed '1d;$d'; }
extract docker/java-jvm.Dockerfile >"$tmp/jvm"
extract docker/java-native.Dockerfile >"$tmp/native"
check "the JVM Dockerfile has a copy" yes "$([[ -s $tmp/jvm ]] && echo yes || echo no)"
check "the native Dockerfile has a copy" yes "$([[ -s $tmp/native ]] && echo yes || echo no)"
check "the JVM Dockerfile's copy is the script" yes "$(cmp -s "$tmp/jvm" scripts/mvn-retry.sh && echo yes || echo no)"
check "the native Dockerfile's copy is the script" yes "$(cmp -s "$tmp/native" scripts/mvn-retry.sh && echo yes || echo no)"
mkdir "$tmp/bin"
cp scripts/mvn-retry.sh "$tmp/bin/mvn-retry"
chmod +x "$tmp/bin/mvn-retry"

# A sleep that waits for nobody and writes down how long it was asked to.
cat >"$tmp/bin/sleep" <<'F'
#!/usr/bin/env bash
echo "$1" >>"$FAKE_WAITS"
F
# A stand-in for Maven and for task. The plan has one "<exit status>|<output>" line per run, the last
# one repeating (\n in the output is a line break). It writes down the arguments and MAVEN_ARGS of each run.
cat >"$tmp/bin/mvnw" <<'F'
#!/usr/bin/env bash
runs=$(($(wc -l <"$FAKE_RUNS") + 1))
echo "$*|${MAVEN_ARGS:-}" >>"$FAKE_RUNS"
line=$(sed -n "${runs}p" "$FAKE_PLAN")
[[ -n $line ]] || line=$(tail -n 1 "$FAKE_PLAN")
printf '%b\n' "${line#*|}"
exit "${line%%|*}"
F
cp "$tmp/bin/mvnw" "$tmp/bin/task"
chmod +x "$tmp/bin/sleep" "$tmp/bin/mvnw" "$tmp/bin/task"

# run <plan line>...: prints "<exit status> <runs>" for the command in $COMMAND (Maven's wrapper by
# default); the runs and the waits stay for a closer look.
run() {
  export FAKE_PLAN="$tmp/plan" FAKE_RUNS="$tmp/runs" FAKE_WAITS="$tmp/waits"
  printf '%s\n' "$@" >"$FAKE_PLAN"
  : >"$FAKE_RUNS"
  : >"$FAKE_WAITS"
  local status=0
  PATH="$tmp/bin:$PATH" mvn-retry "${COMMAND:-mvnw}" build >"$tmp/out" 2>&1 || status=$?
  echo "$status $(wc -l <"$FAKE_RUNS" | tr -d ' ')"
}

check "a build that works runs once" "0 1" "$(run '0|BUILD SUCCESS')"

# Failed transfers that may work the next time, as Maven or the wrapper print them.
central='from/to central (https://repo.maven.apache.org/maven2)'
again=(
  "[ERROR] Failed to execute goal: Could not transfer artifact a:b:pom:1 $central: status code: 429, reason phrase: Too Many Requests (429)"
  "[ERROR] Could not transfer artifact a:b:jar:1 $central: status code: 503, reason phrase: Service Unavailable (503)"
  "[ERROR] Could not transfer artifact a:b:jar:1 $central: status code: 408, reason phrase: Request Timeout (408)"
  "[test] [ERROR] Could not transfer artifact a:b:jar:1 $central: status code: 429, reason phrase: Too Many Requests (429)"
  "[ERROR] Could not transfer artifact a:b:jar:1 $central: Connect to repo.maven.apache.org:443 failed: Connect timed out"
  "[ERROR] Could not transfer artifact a:b:jar:1 $central: Read timed out"
  "[ERROR] Could not transfer artifact a:b:jar:1 $central: Transfer failed: Connection reset"
  "[ERROR] Could not transfer metadata a:b/maven-metadata.xml $central: Premature end of Content-Length delimited message body"
  "[ERROR] Could not transfer artifact a:b:jar:1 $central: repo.maven.apache.org: Name or service not known"
  'curl: Failed to fetch https://repo.maven.apache.org/maven2/org/apache/maven/apache-maven/3.10.2/apache-maven-3.10.2-bin.zip'
  'wget: Failed to fetch https://repo.maven.apache.org/maven2/org/apache/maven/apache-maven/3.10.2/apache-maven-3.10.2-bin.zip'
)
for message in "${again[@]}"; do
  check "tries again after: ${message:0:70}" "0 2" "$(run "1|$message" '0|BUILD SUCCESS')"
done

# Failures that a second try would not change.
no_use=(
  "[ERROR] Could not transfer artifact a:b:jar:1 $central: status code: 401, reason phrase: Unauthorized (401)"
  "[ERROR] Could not transfer artifact a:b:jar:1 $central: status code: 403, reason phrase: Forbidden (403)"
  "[ERROR] Could not transfer artifact a:b:jar:1 $central: status code: 404, reason phrase: Not Found (404)"
  '[ERROR] Tests run: 1, Failures: 0, Errors: 1 - SocketTimeoutException: Read timed out'
  '[ERROR] Connection reset by a test'
  '[ERROR] COMPILATION ERROR'
)
for message in "${no_use[@]}"; do
  check "fails at once: ${message:0:70}" "1 1" "$(run "1|$message")"
done
# The edges of the 4xx that fail at once: a table of status codes and what is done with them.
for code in 400 401 402 403 404 405 407 409 410 428 430 451 499; do
  check "status $code fails at once" "1 1" "$(run "1|[ERROR] Could not transfer artifact a:b:jar:1 $central: status code: $code")"
done
for code in 408 429 500 502 503 504 599; do
  check "status $code is tried again" "0 2" "$(run "1|[ERROR] Could not transfer artifact a:b:jar:1 $central: status code: $code" '0|BUILD SUCCESS')"
done
check "its own exit status is kept" "3 1" "$(run '3|[ERROR] COMPILATION ERROR')"
check "a warning about a download does not make a failed build repeat" "1 1" \
  "$(run '1|[WARNING] Could not transfer metadata a:b from/to mirror\n[ERROR] COMPILATION ERROR')"
check "a download that fails and then a compile error stops at the compile error" "1 2" \
  "$(run "1|[ERROR] Could not transfer artifact a:b:jar:1 $central: status code: 429" '1|[ERROR] COMPILATION ERROR')"
check "a mix of a download that cannot work and one that can is tried again" "0 2" \
  "$(run "1|[ERROR] Could not transfer artifact a:b:jar:1 $central: status code: 404\n[ERROR] Could not transfer artifact c:d:jar:1 $central: status code: 429" '0|BUILD SUCCESS')"

never="[ERROR] Could not transfer artifact a:b:jar:1 $central: status code: 429"
check "a download that never works gives up after six tries" "1 6" "$(run "1|$never")"
check "its exit status is kept then too" "2 6" "$(run "2|$never")"
check "the first try is plain and the later ones ask Maven to try failed downloads again" \
  "build||build|-U |build|-U |build|-U |build|-U |build|-U " "$(paste -sd'|' "$tmp/runs")"
waits_ok=yes
n=0
while read -r wait; do
  n=$((n + 1))
  [[ $wait -ge $((n * 30)) && $wait -lt $((n * 30 + 30)) ]] || waits_ok=no
done <"$tmp/waits"
check "five waits, each of a thirty seconds longer range than the one before" "yes 5" "$waits_ok $(wc -l <"$tmp/waits" | tr -d ' ')"

# What the developer's MAVEN_ARGS holds stays, and -U is added once.
MAVEN_ARGS="-T 2" run "1|$never" >/dev/null
check "MAVEN_ARGS that is set keeps its value and gets -U" "build|-T 2|build|-U -T 2" "$(paste -sd'|' "$tmp/runs" | cut -d'|' -f1-4)"
MAVEN_ARGS="-U -T 2" run "1|$never" >/dev/null
check "MAVEN_ARGS that has -U is left alone" "build|-U -T 2|build|-U -T 2" "$(paste -sd'|' "$tmp/runs" | cut -d'|' -f1-4)"

for command in task "$tmp/bin/mvnw"; do
  COMMAND=$command run "1|$never" >/dev/null
  check "$(basename "$command") gets -U in MAVEN_ARGS from the second try on" "build||build|-U " "$(paste -sd'|' "$tmp/runs" | cut -d'|' -f1-4)"
done

if [[ $failures -gt 0 ]]; then
  echo "$failures check(s) failed" >&2
  exit 1
fi
