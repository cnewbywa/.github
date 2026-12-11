#!/usr/bin/env bash
# Tests the retry script (scripts/mvn-retry.sh, which the image Dockerfiles carry a copy of): it tries
# again after a failed download and only then.
set -euo pipefail

cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
failures=0

check() {
  local what=$1 expected=$2 got=$3
  if [[ $got == "$expected" ]]; then
    echo "ok   $what"
  else
    echo "FAIL $what: expected '$expected', got '$got'"
    failures=$((failures + 1))
  fi
}

# The Dockerfiles cannot reach this repository's scripts, so each carries a copy, between the
# heredoc's opening line and its end.
extract() { sed -n "/<<'EOF'/,/^EOF\$/p" "$1" | sed '1d;$d'; }
extract docker/java-jvm.Dockerfile >"$tmp/jvm"
extract docker/java-native.Dockerfile >"$tmp/native"
check "the JVM Dockerfile carries the script" yes "$([[ -s $tmp/jvm ]] && echo yes || echo no)"
check "the native Dockerfile carries the script" yes "$([[ -s $tmp/native ]] && echo yes || echo no)"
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
# A stand-in for Maven. The plan has one "<exit status>|<output>" line per run, the last one
# repeating. It writes down the arguments of each run.
cat >"$tmp/bin/mvnw" <<'F'
#!/usr/bin/env bash
runs=$(($(wc -l <"$FAKE_RUNS") + 1))
echo "$*" >>"$FAKE_RUNS"
line=$(sed -n "${runs}p" "$FAKE_PLAN")
[[ -n $line ]] || line=$(tail -n 1 "$FAKE_PLAN")
echo "${line#*|}"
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

# One sample of every kind of failed download the script knows, as Maven or the wrapper print it.
samples=(
  '[ERROR] Failed to execute goal on project x: Could not transfer artifact a:b:pom:1 from/to central'
  '[ERROR] Could not resolve: status code: 429, reason phrase: Too Many Requests (429)'
  '[ERROR] Failed: status code: 503, reason phrase: Service Unavailable (503)'
  '[ERROR] Too Many Requests'
  '[ERROR] Connection reset'
  '[ERROR] Connect timed out: Connection timed out'
  '[ERROR] Read timed out'
  '[ERROR] Premature end of Content-Length delimited message body'
  '[ERROR] repo.maven.apache.org: UnknownHostException'
  'curl: Failed to fetch https://repo.maven.apache.org/maven2/org/apache/maven/apache-maven/3.10.2/apache-maven-3.10.2-bin.zip'
)
for message in "${samples[@]}"; do
  check "tries again after: ${message:0:60}" "0 2" "$(run "1|$message" '0|BUILD SUCCESS')"
done

check "a compile error fails at once, with its own exit status" "3 1" "$(run '3|[ERROR] COMPILATION ERROR')"
check "a warning about a download does not make a failed build repeat" "1 1" \
  "$(run '1|[WARNING] Could not transfer metadata a:b from/to mirror
[ERROR] COMPILATION ERROR')"
check "a download that fails and then a compile error stops at the compile error" "1 2" \
  "$(run '1|[ERROR] Could not transfer artifact a:b:jar:1' '1|[ERROR] COMPILATION ERROR')"
check "a download that never works gives up after six tries" "1 6" \
  "$(run '1|[ERROR] Could not transfer artifact a:b:jar:1')"
check "its exit status is kept" "2 6" "$(run '2|[ERROR] Could not transfer artifact a:b:jar:1')"

check "the first try is plain and the later ones ask Maven to try failed downloads again" \
  "build|build -U|build -U|build -U|build -U|build -U" "$(paste -sd'|' "$tmp/runs")"
COMMAND=task run '1|[ERROR] Could not transfer artifact a:b:jar:1' >/dev/null
check "another command is run as it was, every time" "build|build|build|build|build|build" "$(paste -sd'|' "$tmp/runs")"
unset COMMAND
waits_ok=yes
n=0
while read -r wait; do
  n=$((n + 1))
  [[ $wait -ge $((n * 30)) && $wait -lt $((n * 30 + 30)) ]] || waits_ok=no
done <"$tmp/waits"
check "five waits, growing by thirty seconds with some chance added" "yes 5" "$waits_ok $(wc -l <"$tmp/waits" | tr -d ' ')"

if [[ $failures -gt 0 ]]; then
  echo "$failures check(s) failed" >&2
  exit 1
fi
