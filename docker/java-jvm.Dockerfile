# JVM image for one service of a Maven monorepo.
# Context: the monorepo root. Build argument: SERVICE=<folder below services/>.
# Maven's repository and distribution from an earlier build, so that they are not downloaded again:
# empty unless the build is given "--build-context maven-cache=<a folder with repository/ and wrapper/>".
FROM scratch AS maven-cache

FROM bellsoft/liberica-openjdk-debian:25 AS build
ARG SERVICE
# Without unzip the Maven wrapper fetches the tar.gz, which fails its pinned zip checksum.
RUN apt-get update && apt-get install -y --no-install-recommends unzip && rm -rf /var/lib/apt/lists/*
# Maven Central downloads fail now and then (and answer 429 to builds that start together): the
# wrapper's Maven and every dependency are fetched through a script that tries again after a failed
# download. (The heredoc needs BuildKit, which every supported Docker has.)
RUN cat > /usr/local/bin/mvn-retry <<'EOF' && chmod +x /usr/local/bin/mvn-retry
#!/usr/bin/env bash
# Runs a command again after a failed Maven download, and only then: a compile or test failure fails
# at once, and so does a download that cannot work (401, 403, 404). Maven Central answers 429 now and
# then, mostly when many builds start together, so the waits grow and differ from build to build.
# From the second try on, Maven is told (MAVEN_ARGS=-U) to retry what it has noted as failed.
# The image Dockerfiles carry a copy of this script (they cannot reach this folder); the test in
# test-mvn-retry.sh fails when a copy differs, so change all three together.
set -uo pipefail
log=$(mktemp)
trap 'rm -f "$log"' EXIT
for attempt in 1 2 3 4 5 6; do
  "$@" 2>&1 | tee "$log"
  status=${PIPESTATUS[0]}
  if [[ $status -eq 0 ]]; then
    exit 0
  fi
  # Only the errors that ended the build count (not a warning about a mirror that was tried first),
  # and of a failed transfer only one that may work the next time: not a 4xx other than 408 and 429.
  # The wrapper's message has no status code, so a wrong distributionUrl is tried too, in vain.
  grep -E '\[ERROR\].*Could not transfer|(curl|wget): Failed to fetch' "$log" |
    grep -vE 'status code: 4(0[0-79]|1[0-9]|2[0-8]|[3-9][0-9])' >/dev/null || exit "$status"
  if [[ $attempt -lt 6 ]]; then
    delay=$((attempt * 30 + RANDOM % 30))
    echo "mvn-retry: a download failed (attempt $attempt of 6); trying again in ${delay}s" >&2
    sleep "$delay"
    [[ ${MAVEN_ARGS:-} == *-U* ]] || export MAVEN_ARGS="-U ${MAVEN_ARGS:-}"
  fi
done
exit "$status"
EOF
COPY --from=maven-cache / /root/.m2/
WORKDIR /src
COPY . .
RUN mvn-retry ./mvnw -B -ntp -pl "services/${SERVICE}" -am package -DskipTests -Dspotless.check.skip=true \
 && mkdir /app \
 && cp "services/${SERVICE}/target/${SERVICE}"-*.jar /app/app.jar \
 && cp -r "services/${SERVICE}/target/lib" /app/lib

FROM gcr.io/distroless/java25-debian13:nonroot@sha256:4618e7a1a1f5177222985347e1ffd503076f6be5837b89c8fd02800bd8551bde
COPY --from=build /app /app
LABEL org.opencontainers.image.licenses="Apache-2.0"
EXPOSE 8080
# No shell or HTTP tools here either: a short-lived small JVM asks the service.
HEALTHCHECK --interval=30s --timeout=10s --start-period=20s --retries=3 \
  CMD ["java", "-Xmx16m", "-XX:+UseSerialGC", "-XX:TieredStopAtLevel=1", "-jar", "/app/app.jar", "--healthcheck"]
ENTRYPOINT ["java", "-XX:MaxRAMPercentage=75", "-jar", "/app/app.jar"]
