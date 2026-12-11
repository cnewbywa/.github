# JVM image for one service of a Maven monorepo.
# Context: the monorepo root. Build argument: SERVICE=<folder below services/>.
FROM bellsoft/liberica-openjdk-debian:25 AS build
ARG SERVICE
# Without unzip the Maven wrapper fetches the tar.gz, which fails its pinned zip checksum.
RUN apt-get update && apt-get install -y --no-install-recommends unzip && rm -rf /var/lib/apt/lists/*
# Maven Central downloads fail now and then (and answer 429 to builds that start together): the
# wrapper's Maven and every dependency are fetched through a script that tries again after a failed
# download. (The heredoc needs BuildKit, which every supported Docker has.)
RUN cat > /usr/local/bin/mvn-retry <<'EOF' && chmod +x /usr/local/bin/mvn-retry
#!/usr/bin/env bash
# Runs a Maven command again after a failed download, and only then: a compile or test failure fails
# at once. Maven Central answers 429 now and then, mostly when many builds start together, so the
# waits grow and differ from build to build. From the second try on, Maven itself (mvn, mvnw) is told
# to retry what it has noted as failed (-U); any other command, such as task, is run as it was.
set -uo pipefail
log=$(mktemp)
update=()
for attempt in 1 2 3 4 5 6; do
  "$@" ${update[@]+"${update[@]}"} 2>&1 | tee "$log"
  status=${PIPESTATUS[0]}
  if [[ $status -eq 0 ]]; then
    exit 0
  fi
  # Only the errors that ended the build count, not a warning about a mirror that was tried first.
  grep -qE '^\[ERROR\].*(Could not transfer|status code: (429|5[0-9][0-9])|Too Many Requests|Connection (reset|timed out)|Read timed out|Premature end of Content-Length|UnknownHostException)|^curl: Failed to fetch' "$log" || exit "$status"
  if [[ $attempt -lt 6 ]]; then
    delay=$((attempt * 30 + RANDOM % 30))
    echo "mvn-retry: a download failed (attempt $attempt of 6); trying again in ${delay}s" >&2
    sleep "$delay"
    case "$(basename "$1")" in mvn | mvnw) update=(-U) ;; esac
  fi
done
exit "$status"
EOF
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
