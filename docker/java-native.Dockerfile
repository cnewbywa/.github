# Native image for one service of a Maven monorepo (Liberica NIK builder).
# Context: the monorepo root. Build argument: SERVICE=<folder below services/>.
FROM bellsoft/liberica-native-image-kit-container:jdk-25-nik-25-glibc AS build
ARG SERVICE
WORKDIR /src
COPY . .
RUN ./mvnw -B -ntp -Pnative -pl "services/${SERVICE}" -am package -DskipTests -Dspotless.check.skip=true \
 && cp "services/${SERVICE}/target/${SERVICE}" /app

# java-base rather than cc: the binary links zlib dynamically.
FROM gcr.io/distroless/java-base-debian13:nonroot
COPY --from=build /app /app
LABEL org.opencontainers.image.licenses="Apache-2.0"
EXPOSE 8080
ENTRYPOINT ["/app"]
