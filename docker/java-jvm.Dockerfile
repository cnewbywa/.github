# JVM image for one service of a Maven monorepo.
# Context: the monorepo root. Build argument: SERVICE=<folder below services/>.
FROM bellsoft/liberica-openjdk-debian:25 AS build
ARG SERVICE
# Without unzip the Maven wrapper fetches the tar.gz, which fails its pinned zip checksum.
RUN apt-get update && apt-get install -y --no-install-recommends unzip && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY . .
# CI passes a mirror of Maven Central, which limits downloads per address; without it, Central.
ARG MAVEN_MIRROR_URL=
RUN [ -z "$MAVEN_MIRROR_URL" ] || { mkdir -p "$HOME/.m2" && printf '<settings><mirrors><mirror><id>google-maven-central</id><mirrorOf>central</mirrorOf><url>%s</url></mirror></mirrors></settings>\n' "$MAVEN_MIRROR_URL" > "$HOME/.m2/settings.xml"; }
# Downloads fail now and then: fetch the wrapper's Maven with retries first.
RUN for i in 1 2 3 4 5; do MVNW_REPOURL="$MAVEN_MIRROR_URL" ./mvnw -B -ntp -q --version && exit 0; sleep $((i * 10)); done; exit 1
RUN MVNW_REPOURL="$MAVEN_MIRROR_URL" ./mvnw -B -ntp -pl "services/${SERVICE}" -am package -DskipTests -Dspotless.check.skip=true \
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
