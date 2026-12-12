# Native image for one service of a Maven monorepo.
# Context: the monorepo root. Build argument: SERVICE=<folder below services/>.
# Compiled on Debian 13 so the binary never needs a newer glibc than the runtime has.
# Maven's repository and distribution from an earlier build, so that they are not downloaded again:
# empty unless the build is given "--build-context maven-cache=<a folder with repository/ and wrapper/>".
FROM scratch AS maven-cache

FROM debian:13-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0 AS build
ARG TARGETARCH
# Liberica NIK from BellSoft's release archive; Renovate updates the release and checksums.
# renovate: nik-release
ARG NIK_RELEASE=25.0.5.1+1-25.0.5.1+6
# renovate: nik-sha256 amd64
ARG NIK_SHA256_AMD64=c1a45472d2b05c0a543e63f0ea60c77bbcd52ff81cb9187f9a315ed42a3b526a
# renovate: nik-sha256 aarch64
ARG NIK_SHA256_ARM64=069305cde4bbf40b56cf7e4eeebbf33d58cab07fc4ea0e0ffdf83baf4aac532f
ARG SERVICE
RUN apt-get update \
 && apt-get install -y --no-install-recommends build-essential zlib1g-dev ca-certificates curl unzip \
 && rm -rf /var/lib/apt/lists/*
RUN case "$TARGETARCH" in \
      amd64) arch=amd64; sha="$NIK_SHA256_AMD64" ;; \
      arm64) arch=aarch64; sha="$NIK_SHA256_ARM64" ;; \
      *) echo "unsupported architecture: $TARGETARCH" >&2; exit 1 ;; \
    esac \
 && file="bellsoft-liberica-vm-openjdk${NIK_RELEASE#*-}-${NIK_RELEASE%-*}-linux-${arch}.tar.gz" \
 && curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL -o /tmp/nik.tar.gz "https://github.com/bell-sw/LibericaNIK/releases/download/${NIK_RELEASE}/${file}" \
 && echo "$sha  /tmp/nik.tar.gz" | sha256sum --check --quiet \
 && mkdir /opt/nik && tar -xzf /tmp/nik.tar.gz -C /opt/nik --strip-components=1 && rm /tmp/nik.tar.gz
ENV JAVA_HOME=/opt/nik GRAALVM_HOME=/opt/nik PATH=/opt/nik/bin:$PATH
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
RUN mvn-retry ./mvnw -B -ntp -Pnative -pl "services/${SERVICE}" -am package -DskipTests -Dspotless.check.skip=true \
 && cp "services/${SERVICE}/target/${SERVICE}" /app

FROM gcr.io/distroless/cc-debian13:nonroot@sha256:29ee70762214fe8190cea04ef1c0a84a8365879e047ce8f911ae5a5ab2355fa2
COPY --from=build /app /app
LABEL org.opencontainers.image.licenses="Apache-2.0"
EXPOSE 8080
# The image has no shell or HTTP tools: the service checks itself.
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 CMD ["/app", "--healthcheck"]
ENTRYPOINT ["/app"]
