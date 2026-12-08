# Native image for one service of a Maven monorepo.
# Context: the monorepo root. Build argument: SERVICE=<folder below services/>.
# Compiled on Debian 13 so the binary never needs a newer glibc than the runtime has.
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
WORKDIR /src
COPY . .
# CI passes a mirror of Maven Central, which limits downloads per address; without it, Central.
ARG MAVEN_MIRROR_URL=
RUN [ -z "$MAVEN_MIRROR_URL" ] || { mkdir -p "$HOME/.m2" && printf '<settings><mirrors><mirror><id>google-maven-central</id><mirrorOf>central</mirrorOf><url>%s</url></mirror></mirrors></settings>\n' "$MAVEN_MIRROR_URL" > "$HOME/.m2/settings.xml"; }
# Downloads fail now and then: fetch the wrapper's Maven with retries first.
RUN for i in 1 2 3 4 5; do MVNW_REPOURL="$MAVEN_MIRROR_URL" ./mvnw -B -ntp -q --version && exit 0; sleep $((i * 10)); done; exit 1
RUN MVNW_REPOURL="$MAVEN_MIRROR_URL" ./mvnw -B -ntp -Pnative -pl "services/${SERVICE}" -am package -DskipTests -Dspotless.check.skip=true \
 && cp "services/${SERVICE}/target/${SERVICE}" /app

FROM gcr.io/distroless/cc-debian13:nonroot@sha256:29ee70762214fe8190cea04ef1c0a84a8365879e047ce8f911ae5a5ab2355fa2
COPY --from=build /app /app
LABEL org.opencontainers.image.licenses="Apache-2.0"
EXPOSE 8080
# The image has no shell or HTTP tools: the service checks itself.
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 CMD ["/app", "--healthcheck"]
ENTRYPOINT ["/app"]
