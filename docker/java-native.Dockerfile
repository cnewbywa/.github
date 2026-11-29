# Native image for one service of a Maven monorepo (Liberica NIK builder).
# Context: the monorepo root. Build argument: SERVICE=<folder below services/>.
# The builder and the runtime are the same Alpaquita glibc line, so the binary's
# glibc is never newer than the one it runs on. Renovate updates the digests together.
FROM bellsoft/liberica-native-image-kit-container:jdk-25-nik-25-glibc@sha256:6716c36d49a6a62bfb806c33b5995c45f47337911785fe8a81f96277d0e30c60 AS build
ARG SERVICE
WORKDIR /src
COPY . .
RUN ./mvnw -B -ntp -Pnative -pl "services/${SERVICE}" -am package -DskipTests -Dspotless.check.skip=true \
 && cp "services/${SERVICE}/target/${SERVICE}" /app

FROM bellsoft/alpaquita-linux-base:stream-glibc@sha256:ef071a3432f46f84edb4c4cbbd74bf9981855a5e13d5a6244f2334fcea585d1f
# Alpaquita starts as root: add a user that cannot log in, and nothing else.
RUN adduser -D -H -u 10001 -s /sbin/nologin app
COPY --from=build --chown=10001:10001 /app /app
LABEL org.opencontainers.image.licenses="Apache-2.0"
USER 10001
EXPOSE 8080
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -q -T 2 -O /dev/null "http://127.0.0.1:${MICRONAUT_SERVER_PORT:-8080}/health" || exit 1
ENTRYPOINT ["/app"]
