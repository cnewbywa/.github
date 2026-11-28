# JVM image for one service of a Maven monorepo.
# Context: the monorepo root. Build argument: SERVICE=<folder below services/>.
FROM bellsoft/liberica-openjdk-debian:25 AS build
ARG SERVICE
# Without unzip the Maven wrapper fetches the tar.gz, which fails its pinned zip checksum.
RUN apt-get update && apt-get install -y --no-install-recommends unzip && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY . .
RUN ./mvnw -B -ntp -pl "services/${SERVICE}" -am package -DskipTests -Dspotless.check.skip=true \
 && mkdir /app \
 && cp "services/${SERVICE}/target/${SERVICE}"-*.jar /app/app.jar \
 && cp -r "services/${SERVICE}/target/lib" /app/lib

FROM gcr.io/distroless/java25-debian13:nonroot
COPY --from=build /app /app
LABEL org.opencontainers.image.licenses="Apache-2.0"
EXPOSE 8080
ENTRYPOINT ["java", "-XX:MaxRAMPercentage=75", "-jar", "/app/app.jar"]
